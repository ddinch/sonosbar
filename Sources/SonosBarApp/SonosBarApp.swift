import AppKit
import SonosCore
import SwiftUI

@main
enum SonosBarEntry {
    static func main() {
        let args = CommandLine.arguments

        if args.contains("--probe") {
            let semaphore = DispatchSemaphore(value: 0)
            Task.detached {
                do {
                    let client = SonosUPnPClient()
                    let groups = try await client.fetchGroups()
                    print("Discovered \(groups.count) group(s):")
                    for g in groups {
                        let track = g.nowPlaying.summaryLine ?? g.transportState.rawValue
                        let htInfo: String = if let ht = g.homeTheaterAudio {
                            " [speech=\(ht.speechEnhancement ? "on" : "off"), night=\(ht.nightSound ? "on" : "off")]"
                        } else {
                            ""
                        }
                        print("  Group [\(g.displayName)] (\(g.transportState.rawValue)) — \(track)\(htInfo)")
                        for m in g.members {
                            print("    • \(m.name) (\(m.ip)) vol=\(m.volume)% muted=\(m.isMuted) ht=\(m.isHomeTheater) sub=\(m.hasBondedSub)")
                        }
                    }
                } catch {
                    FileHandle.standardError.write(Data("Probe failed: \(error.localizedDescription)\n".utf8))
                    exit(1)
                }
                semaphore.signal()
            }
            semaphore.wait()
            return
        }

        if let idx = args.firstIndex(of: "--render-preview") {
            let outDir = args.indices.contains(idx + 1) ? args[idx + 1] : "preview-shots"
            MainActor.assumeIsolated {
                PreviewRenderer.run(outputDirectory: outDir)
            }
            return
        }

        MainActor.assumeIsolated {
            let app = NSApplication.shared
            let delegate = AppDelegate()
            app.delegate = delegate
            app.setActivationPolicy(.accessory)
            withExtendedLifetime(delegate) {
                app.run()
            }
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var controller: MenuBarController?
    private var store: SonosStore?
    private var updater: AppUpdater?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let isDemo = CommandLine.arguments.contains("--demo")
        let store = isDemo
            ? SonosStore(client: DemoTransport())
            : SonosStore()
        let updater = AppUpdater(disabled: isDemo)
        self.store = store
        self.updater = updater
        let controller = MenuBarController(store: store, updater: updater)
        self.controller = controller
        store.startPolling()
        updater.startAutomaticChecks()
        PopoverInspector.runIfRequested(store: store, controller: controller)
    }
}

// MARK: - Visual verification harness

/// Renders the real panel (the same `MenuPanel` + Liquid Glass surface + SwiftUI content the menu
/// bar opens) over a known backdrop, on screen for a moment, and captures this app's own windows.
/// `ImageRenderer` can't draw glass or AppKit-backed controls such as the system `Slider`, so it
/// would show a different app from the one people use.
@MainActor
private enum PreviewRenderer {
    static func run(outputDirectory: String) {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()

        let dirURL = URL(fileURLWithPath: outputDirectory, isDirectory: true)
        try? FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
        let groups = DemoData.sampleGroups

        render(SonosStore(previewGroups: groups), appearance: .darkAqua, to: dirURL.appendingPathComponent("sonosbar-dark.png"))
        render(SonosStore(previewGroups: groups), appearance: .aqua, to: dirURL.appendingPathComponent("sonosbar-light.png"))

        let dragging = SonosStore(
            previewGroups: groups,
            draggedSpeakerID: "RINCON_00000000000301400",
            activeDropTarget: .group(coordinatorID: "RINCON_00000000000401400")
        )
        dragging.dragLocation = CGPoint(x: 150, y: 262)
        render(dragging, appearance: .darkAqua, to: dirURL.appendingPathComponent("sonosbar-drag-dark.png"))

        let ungrouping = SonosStore(
            previewGroups: groups,
            draggedSpeakerID: "RINCON_00000000000301400",
            activeDropTarget: .ungroup
        )
        ungrouping.dragLocation = CGPoint(x: 150, y: 405)
        render(ungrouping, appearance: .aqua, to: dirURL.appendingPathComponent("sonosbar-ungroup-light.png"))

        var solo = groups
        solo = GroupingPlanner.applying(.ungroup(speakerID: "RINCON_00000000000301400"), to: solo)
        solo = GroupingPlanner.applying(.ungroup(speakerID: "RINCON_00000000000201400"), to: solo)
        render(SonosStore(previewGroups: solo), appearance: .darkAqua, to: dirURL.appendingPathComponent("sonosbar-solo-dark.png"))

        render(SonosStore(previewGroups: []), appearance: .darkAqua, to: dirURL.appendingPathComponent("sonosbar-empty-dark.png"))
    }

    private static func render(_ store: SonosStore, appearance: NSAppearance.Name, to url: URL) {
        let screen = NSScreen.main ?? NSScreen.screens[0]
        let prevAppearance = NSApp.appearance
        NSApp.appearance = NSAppearance(named: appearance)
        defer { NSApp.appearance = prevAppearance }

        let host = NSHostingView(rootView: PopoverView(store: store, updater: AppUpdater(currentVersionString: "1.2.0", disabled: true)))
        host.appearance = NSAppearance(named: appearance)
        let contentSize = host.fittingSize
        host.sizingOptions = []
        host.setFrameSize(NSSize(width: NativeMenuMetrics.shellWidth, height: max(120, ceil(contentSize.height))))

        let menu = NSMenu()
        let item = NSMenuItem()
        item.view = host
        menu.addItem(item)

        let menuOrigin = NSPoint(
            x: round(screen.visibleFrame.midX - NativeMenuMetrics.shellWidth / 2),
            y: round(screen.visibleFrame.maxY - 60)
        )

        let resultBox = CaptureFlag()
        let isDark = appearance == .darkAqua
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.50) {
            if let menuWin = host.window {
                let captureRect = menuWin.frame.insetBy(dx: -36, dy: -36)
                resultBox.ok = WindowCapture.captureOverGradient(
                    windowNumber: menuWin.windowNumber,
                    screenRect: captureRect,
                    dark: isDark,
                    to: url
                )
            }
            menu.cancelTracking()
        }

        menu.popUp(positioning: nil, at: menuOrigin, in: nil)

        if resultBox.ok {
            print("Rendered \(url.path)")
        } else if renderFlat(store, appearance: appearance, size: contentSize, to: url) {
            print("Rendered \(url.path) (flat fallback: the session is locked or the display is asleep)")
        } else {
            FileHandle.standardError.write(Data("Failed to render \(url.lastPathComponent)\n".utf8))
        }
    }

    @MainActor
    private final class CaptureFlag {
        var ok = false
    }

    /// Off-screen render of the same view tree on a flat stand-in shell, for when the window
    /// server isn't compositing (screen locked, display asleep).
    private static func renderFlat(_ store: SonosStore, appearance: NSAppearance.Name, size: CGSize, to url: URL) -> Bool {
        let shape = RoundedRectangle(cornerRadius: NativeMenuMetrics.shellCornerRadius, style: .continuous)
        let view = PopoverView(store: store)
            .background(Color(nsColor: .windowBackgroundColor), in: shape)
            .overlay(shape.strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1))
            .padding(24)
            .background(appearance == .darkAqua ? Color(white: 0.12) : Color(white: 0.86))
        let host = NSHostingView(rootView: view)
        host.appearance = NSAppearance(named: appearance)
        host.frame = NSRect(origin: .zero, size: CGSize(width: size.width + 48, height: size.height + 48))
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: appearance)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return false }
        host.cacheDisplay(in: host.bounds, to: rep)
        guard let png = rep.representation(using: .png, properties: [:]) else { return false }
        return (try? png.write(to: url)) != nil
    }
}

/// A soft, wallpaper-like gradient so the glass in captures reads the way it does on a desktop.
@MainActor
private enum PreviewBackdrop {
    static func make(dark: Bool) -> NSView {
        let view = NSView()
        view.wantsLayer = true
        let gradient = CAGradientLayer()
        gradient.colors = (dark
            ? [NSColor(red: 0.12, green: 0.20, blue: 0.42, alpha: 1), NSColor(red: 0.36, green: 0.14, blue: 0.34, alpha: 1), NSColor(red: 0.05, green: 0.07, blue: 0.12, alpha: 1)]
            : [NSColor(red: 0.55, green: 0.74, blue: 0.96, alpha: 1), NSColor(red: 0.97, green: 0.78, blue: 0.74, alpha: 1), NSColor(red: 0.80, green: 0.88, blue: 0.74, alpha: 1)]
        ).map(\.cgColor)
        gradient.startPoint = CGPoint(x: 0, y: 1)
        gradient.endPoint = CGPoint(x: 1, y: 0)
        view.layer = gradient
        return view
    }
}

/// Captures this process's own on-screen windows (no screen-recording permission needed for
/// them). `CGWindowListCreateImage` is looked up at runtime: the macOS 15+ SDK hides it in
/// favour of ScreenCaptureKit, which always requires the permission. The capture waits on the
/// window server, which can wait on this app's main thread, so it must run off the main thread:
/// use `captureOffMain`.
enum WindowCapture {
    /// Runs the capture on a background thread while the main run loop keeps rendering.
    @MainActor
    static func captureOffMain(windows: [Int], screenRect: NSRect, to url: URL) async -> Bool {
        await Task.detached(priority: .userInitiated) {
            capture(windows: windows, screenRect: screenRect, to: url)
        }.value
    }

    /// Synchronous variant for the preview harness: spins the main run loop until done.
    @MainActor
    static func captureSpinning(windows: [Int], screenRect: NSRect, to url: URL) -> Bool {
        let box = ResultBox()
        DispatchQueue.global(qos: .userInitiated).async {
            let ok = capture(windows: windows, screenRect: screenRect, to: url)
            box.set(ok)
        }
        let deadline = Date().addingTimeInterval(15)
        while box.value == nil, Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        return box.value ?? false
    }

    private final class ResultBox: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: Bool?
        var value: Bool? { lock.withLock { stored } }
        func set(_ v: Bool) { lock.withLock { stored = v } }
    }

    private typealias CreateImageFn = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?

    /// Captures a single native `NSMenu` window (with its WindowServer shadow) and composites
    /// it onto a soft wallpaper gradient for documentation screenshots.
    nonisolated static func captureOverGradient(windowNumber: Int, screenRect: NSRect, dark: Bool, to url: URL) -> Bool {
        guard let menuImage = image(windowNumber: windowNumber, screenRect: screenRect),
              !isBlank(menuImage) else { return false }
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let context = CGContext(
            data: nil,
            width: menuImage.width,
            height: menuImage.height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return false }

        let bounds = CGRect(x: 0, y: 0, width: menuImage.width, height: menuImage.height)
        let colors: [CGColor] = dark
            ? [
                CGColor(srgbRed: 0.12, green: 0.20, blue: 0.42, alpha: 1),
                CGColor(srgbRed: 0.36, green: 0.14, blue: 0.34, alpha: 1),
                CGColor(srgbRed: 0.05, green: 0.07, blue: 0.12, alpha: 1),
            ]
            : [
                CGColor(srgbRed: 0.55, green: 0.74, blue: 0.96, alpha: 1),
                CGColor(srgbRed: 0.97, green: 0.78, blue: 0.74, alpha: 1),
                CGColor(srgbRed: 0.80, green: 0.88, blue: 0.74, alpha: 1),
            ]
        if let gradient = CGGradient(colorsSpace: colorSpace, colors: colors as CFArray, locations: [0, 0.5, 1]) {
            context.drawLinearGradient(
                gradient,
                start: CGPoint(x: 0, y: bounds.height),
                end: CGPoint(x: bounds.width, y: 0),
                options: []
            )
        }
        context.draw(menuImage, in: bounds)
        guard let composed = context.makeImage(),
              let png = NSBitmapImageRep(cgImage: composed).representation(using: .png, properties: [:]) else { return false }
        return (try? png.write(to: url)) != nil
    }

    /// Composites the given windows (bottom to top), each captured on its own with its alpha.
    nonisolated static func capture(windows: [Int], screenRect: NSRect, to url: URL) -> Bool {
        let images = windows.compactMap { image(windowNumber: $0, screenRect: screenRect) }
        // A locked session returns fully transparent images rather than failing.
        guard let top = images.last, !isBlank(top) else { return false }
        guard let first = images.first,
              let context = CGContext(data: nil, width: first.width, height: first.height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return false }
        let bounds = CGRect(x: 0, y: 0, width: first.width, height: first.height)
        images.forEach { context.draw($0, in: bounds) }
        guard let composed = context.makeImage(),
              let png = NSBitmapImageRep(cgImage: composed).representation(using: .png, properties: [:]) else { return false }
        return (try? png.write(to: url)) != nil
    }

    nonisolated private static func isBlank(_ image: CGImage) -> Bool {
        guard let context = CGContext(data: nil, width: 32, height: 32, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return true }
        context.draw(image, in: CGRect(x: 0, y: 0, width: 32, height: 32))
        guard let data = context.data else { return true }
        let bytes = data.bindMemory(to: UInt8.self, capacity: 32 * 32 * 4)
        return !(0..<(32 * 32)).contains { bytes[$0 * 4 + 3] > 8 }
    }

    nonisolated private static func image(windowNumber: Int, screenRect: NSRect) -> CGImage? {
        guard let handle = dlopen(nil, RTLD_NOW),
              let symbol = dlsym(handle, "CGWindowListCreateImage") else { return nil }
        let create = unsafeBitCast(symbol, to: CreateImageFn.self)
        let primaryHeight = CGDisplayBounds(CGMainDisplayID()).height
        let rect = CGRect(x: screenRect.minX, y: primaryHeight - screenRect.maxY, width: screenRect.width, height: screenRect.height)
        // kCGWindowListOptionIncludingWindow: just this window, with its shadow.
        return create(rect, 1 << 3, CGWindowID(windowNumber), 0)?.takeRetainedValue()
    }
}
