import AppKit
import SonosCore
import SwiftUI

// Why not `MenuBarExtra(.window)`: on macOS 26/27 its host window draws a second system glass
// layer and a window-server shadow at the host's own (tighter) corner radius, behind whatever
// the content draws, and it never shrinks when the content does. Every workaround (clearing the
// container background, reshaping the host's private `NSGlassEffectView`s, turning the shadow
// off and faking one from a child window, re-fitting the frame after each layout) fights the
// host. Owning the status item and a borderless panel means exactly one glass surface, one
// corner radius, a shadow the window server derives from that same shape, and a frame that is
// only ever set here, top edge pinned.

/// The borderless, non-activating panel that hosts the menu. Becomes key (so ⌘R, ⌘Q and Esc
/// work) without activating the app or stealing focus from the frontmost app, like the
/// system's own menu extras.
final class MenuPanel: NSPanel {
    var onCancel: (() -> Void)?

    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: NativeMenuMetrics.shellWidth, height: 200),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        isOpaque = false
        backgroundColor = .clear
        // On macOS 26/27 the window server strokes a hairline rim around the *key* window's
        // shadow at the window's own corner, which for a borderless window is square: a second,
        // tighter corner outside the glass. The shadow comes from `MenuPanelShadow` instead.
        hasShadow = false
        level = .popUpMenu
        collectionBehavior = [.moveToActiveSpace, .transient, .ignoresCycle, .fullScreenAuxiliary]
        isMovable = false
        isMovableByWindowBackground = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        becomesKeyOnlyIfNeeded = false
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        onCancel?()
    }
}

/// The panel's single surface: Liquid Glass on macOS 26+, the menu material on macOS 15.
/// Both are rounded with public API (`cornerRadius` / `maskImage`), so the window's alpha,
/// and with it the window-server shadow, has exactly the shell's continuous corner.
@MainActor
enum MenuPanelSurface {
    static func make(hosting content: NSView, cornerRadius: CGFloat) -> NSView {
        if #available(macOS 26.0, *) {
            let glass = MenuGlassView()
            glass.style = .regular
            glass.cornerRadius = cornerRadius
            glass.contentView = content
            return glass
        }
        let effect = NSVisualEffectView()
        effect.material = .menu
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.maskImage = roundedMask(cornerRadius: cornerRadius)
        content.translatesAutoresizingMaskIntoConstraints = false
        effect.addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: effect.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: effect.trailingAnchor),
            content.topAnchor.constraint(equalTo: effect.topAnchor),
            content.bottomAnchor.constraint(equalTo: effect.bottomAnchor),
        ])
        return effect
    }

    private static func roundedMask(cornerRadius: CGFloat) -> NSImage {
        let edge = cornerRadius * 2 + 1
        let image = NSImage(size: NSSize(width: edge, height: edge), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: cornerRadius, yRadius: cornerRadius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: cornerRadius, left: cornerRadius, bottom: cornerRadius, right: cornerRadius)
        image.resizingMode = .stretch
        return image
    }
}

/// Liquid Glass with the light identity system menus have: over a dark wallpaper, untinted light
/// glass lenses the desktop into a muddy grey, so light mode gets a white wash; dark stays pure.
@available(macOS 26.0, *)
final class MenuGlassView: NSGlassEffectView {
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyTint()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        applyTint()
    }

    private func applyTint() {
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let tint: NSColor? = isDark ? nil : NSColor.white.withAlphaComponent(0.5)
        if tintColor != tint { tintColor = tint }
    }
}

/// SwiftUI root inside the panel: the menu pinned to the top edge, so while the window animates
/// to a new height the content never re-centres or slides.
private struct MenuPanelRoot: View {
    @Bindable var store: SonosStore
    let maxListHeight: CGFloat
    let onHeightChange: (CGFloat) -> Void

    var body: some View {
        PopoverView(store: store, maxListHeight: maxListHeight, onHeightChange: onHeightChange)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

/// Owns the status item and the panel: open/close, placement, outside-click dismissal and
/// height fitting.
@MainActor
final class MenuBarController: NSObject, NSWindowDelegate {
    private let store: SonosStore
    private let statusItem: NSStatusItem
    private let panel = MenuPanel()
    private let shadow = MenuPanelShadow(cornerRadius: NativeMenuMetrics.shellCornerRadius)
    private let hostingView: NSHostingView<MenuPanelRoot>
    /// Off-screen copy of the menu used only to measure its natural height before opening.
    private let measuringView: NSHostingView<PopoverView>
    private var contentHeight: CGFloat = 0
    private var eventMonitors: [Any] = []
    private var observers: [NSObjectProtocol] = []
    private var isClosing = false
    private var lastCloseRequest = Date.distantPast

    var isOpen: Bool { panel.isVisible && !isClosing }

    init(store: SonosStore) {
        self.store = store
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        hostingView = NSHostingView(rootView: MenuPanelRoot(store: store, maxListHeight: 520, onHeightChange: { _ in }))
        measuringView = NSHostingView(rootView: PopoverView(store: store))
        super.init()

        // The panel, not SwiftUI, decides the window size.
        hostingView.sizingOptions = []
        panel.contentView = MenuPanelSurface.make(hosting: hostingView, cornerRadius: NativeMenuMetrics.shellCornerRadius)
        panel.delegate = self
        panel.onCancel = { [weak self] in self?.close() }
        installRootView(maxListHeight: 520)

        if let button = statusItem.button {
            button.target = self
            button.action = #selector(statusItemClicked(_:))
            // System menu extras open on mouse-down, not mouse-up.
            button.sendAction(on: [.leftMouseDown, .rightMouseDown])
            button.setAccessibilityLabel("Sonos")
        }
        updateStatusIcon()
        observeStatusIcon()
    }

    private func installRootView(maxListHeight: CGFloat) {
        hostingView.rootView = MenuPanelRoot(store: store, maxListHeight: maxListHeight) { [weak self] height in
            self?.contentHeightDidChange(height)
        }
    }

    // MARK: Status icon

    private func updateStatusIcon() {
        let name = store.anyPlaying ? "hifispeaker.2.fill" : "hifispeaker.2"
        let image = NSImage(systemSymbolName: name, accessibilityDescription: "Sonos")
        image?.isTemplate = true
        statusItem.button?.image = image
    }

    private func observeStatusIcon() {
        withObservationTracking {
            _ = store.anyPlaying
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.updateStatusIcon()
                self?.observeStatusIcon()
            }
        }
    }

    // MARK: Open / close

    @objc private func statusItemClicked(_ sender: Any?) {
        if isOpen {
            close()
        } else if Date().timeIntervalSince(lastCloseRequest) > 0.3 {
            // The same mouse-down that toggles the menu closed can first resign the panel's key
            // status; without this it would close and immediately reopen.
            open()
        }
    }

    func open() {
        guard let button = statusItem.button, let buttonWindow = button.window else { return }
        let itemFrame = buttonWindow.convertToScreen(button.convert(button.bounds, to: nil))
        let screen = buttonWindow.screen ?? NSScreen.main ?? NSScreen.screens[0]

        let top = min(itemFrame.minY, screen.visibleFrame.maxY) - MenuPanelGeometry.gapBelowMenuBar
        let maxHeight = MenuPanelGeometry.maxHeight(top: top, visibleFrame: screen.visibleFrame)
        let maxListHeight = max(160, min(520, maxHeight - NativeMenuMetrics.chromeHeightEstimate))
        installRootView(maxListHeight: maxListHeight)

        // Measure the content's natural height before the panel is on screen, so it opens at its
        // final size instead of growing into it.
        measuringView.rootView = PopoverView(store: store, maxListHeight: maxListHeight)
        measuringView.appearance = buttonWindow.effectiveAppearance
        let measured = measuringView.fittingSize.height
        if measured > 1 { contentHeight = measured }

        let frame = MenuPanelGeometry.frame(
            contentSize: CGSize(width: NativeMenuMetrics.shellWidth, height: max(contentHeight, 120)),
            statusItemFrame: itemFrame,
            screenFrame: screen.frame,
            visibleFrame: screen.visibleFrame
        )
        isClosing = false
        panel.setFrame(frame, display: true)
        panel.alphaValue = 0
        panel.makeKeyAndOrderFront(nil)
        shadow.attach(to: panel)
        button.highlight(true)

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.12
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1
            shadow.window.animator().alphaValue = 1
        }

        store.startPolling()
        store.refreshOnPopoverOpen()
        installDismissalMonitors()
    }

    func close() {
        guard panel.isVisible, !isClosing else { return }
        isClosing = true
        lastCloseRequest = Date()
        removeDismissalMonitors()
        statusItem.button?.highlight(false)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.14
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().alphaValue = 0
            shadow.window.animator().alphaValue = 0
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.isClosing else { return }
                self.shadow.detach()
                self.panel.orderOut(nil)
                self.panel.alphaValue = 1
                self.isClosing = false
                self.store.cancelDrag()
            }
        }
    }

    private func installDismissalMonitors() {
        removeDismissalMonitors()
        // A click in any other app closes the menu, exactly like a system menu.
        if let global = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown],
            handler: { [weak self] _ in MainActor.assumeIsolated { self?.close() } }
        ) {
            eventMonitors.append(global)
        }
        let center = NSWorkspace.shared.notificationCenter
        observers.append(center.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
        })
    }

    private func removeDismissalMonitors() {
        eventMonitors.forEach(NSEvent.removeMonitor)
        eventMonitors.removeAll()
        observers.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
        observers.removeAll()
    }

    func windowDidResignKey(_ notification: Notification) {
        // Another window took focus (a click elsewhere, Mission Control, a dialog).
        close()
    }

    // MARK: Height fitting

    private func contentHeightDidChange(_ height: CGFloat) {
        guard height.isFinite, height > 0 else { return }
        let previous = contentHeight
        contentHeight = height
        guard panel.isVisible, !isClosing, abs(previous - height) > 0.5 else { return }
        let visible = panel.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? .zero
        guard let target = MenuPanelGeometry.resized(current: panel.frame, toHeight: height, visibleFrame: visible) else { return }

        // The content's own spring moves rows and the footer over ~0.3s; the window follows on
        // the house curve so the glass edge, corners and shadow travel with the footer.
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.30
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1, 0.36, 1)
            context.allowsImplicitAnimation = true
            panel.animator().setFrame(target, display: true)
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated { self?.shadow.follow() }
        }
    }

    // The shadow tracks every animation step of the panel's frame.
    func windowDidResize(_ notification: Notification) {
        shadow.follow()
    }

    func windowDidMove(_ notification: Notification) {
        shadow.follow()
    }

    // MARK: Inspection support

    var panelWindow: NSWindow { panel }
    var shadowWindow: NSWindow { shadow.window }
}

/// The menu's drop shadow, at the shell's continuous corner, drawn from a click-through
/// borderless window ordered just below the panel as a child window. The shadow is cut out
/// under the shell so it never darkens the glass.
@MainActor
final class MenuPanelShadow {
    struct Style: Equatable {
        var cornerRadius: CGFloat
        var opacity: Double = 0.28
        var blur: CGFloat = 16
        var y: CGFloat = 6
        /// Room for the blur to fall off before the shadow window's edge.
        var pad: CGFloat { blur * 2.5 + abs(y) + 2 }
    }

    let window: NSWindow
    let style: Style
    private weak var parent: NSWindow?

    init(cornerRadius: CGFloat) {
        style = Style(cornerRadius: cornerRadius)
        window = NSWindow(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        window.collectionBehavior = [.moveToActiveSpace, .transient, .ignoresCycle, .fullScreenAuxiliary]
        let host = NSHostingView(rootView: MenuPanelShadowView(style: style))
        host.sizingOptions = []
        window.contentView = host
    }

    func attach(to parent: NSWindow) {
        self.parent = parent
        window.level = parent.level
        window.alphaValue = parent.alphaValue
        follow()
        if window.parent !== parent {
            parent.addChildWindow(window, ordered: .below)
        }
        window.order(.below, relativeTo: parent.windowNumber)
    }

    func follow() {
        guard let parent else { return }
        let frame = parent.frame.insetBy(dx: -style.pad, dy: -style.pad)
        if window.frame != frame { window.setFrame(frame, display: true) }
    }

    func detach() {
        parent?.removeChildWindow(window)
        window.orderOut(nil)
        parent = nil
    }
}

struct MenuPanelShadowView: View {
    let style: MenuPanelShadow.Style

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: style.cornerRadius, style: .continuous)
        shape
            .fill(Color.black)
            .shadow(color: .black.opacity(style.opacity), radius: style.blur, y: style.y)
            .padding(style.pad)
            // Keep only what falls outside the shell: the glass above stays untouched.
            .mask {
                Rectangle()
                    .overlay(shape.padding(style.pad).blendMode(.destinationOut))
                    .compositingGroup()
            }
            .allowsHitTesting(false)
    }
}

