import AppKit
import SonosCore
import SwiftUI

/// Owns the macOS status item and native `NSMenu`.
///
/// Using a real `NSMenu` with a single custom `NSMenuItem.view` gives SonosBar the exact
/// macOS Liquid Glass surface, corner radius, specular rim, drop shadow, open/close animation,
/// outside-click dismissal, Esc handling, and Space switching that first-party menu bar extras
/// (Sound, Wi-Fi, Battery) use — with zero custom panel or shadow hacks.
@MainActor
final class MenuBarController: NSObject, NSMenuDelegate {
    private let store: SonosStore
    private let updater: AppUpdater
    private let statusItem: NSStatusItem
    private let menu: NSMenu
    private let contentItem: NSMenuItem
    private let hostingView: NSHostingView<PopoverView>
    private let activeIcon: NSImage?
    private let idleIcon: NSImage?
    private var lastAnyPlaying: Bool?
    private var lastMaxListHeight: CGFloat = 0
    private var contentHeight: CGFloat = 0
    private var keyMonitor: Any?

    init(store: SonosStore, updater: AppUpdater) {
        self.store = store
        self.updater = updater
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        menu = NSMenu()
        contentItem = NSMenuItem()
        hostingView = NSHostingView(rootView: PopoverView(store: store, updater: updater))

        let active = NSImage(systemSymbolName: "hifispeaker.fill", accessibilityDescription: "Sonos")
        active?.isTemplate = true
        self.activeIcon = active

        let idle = NSImage(systemSymbolName: "hifispeaker", accessibilityDescription: "Sonos")
        idle?.isTemplate = true
        self.idleIcon = idle

        super.init()

        contentItem.view = hostingView
        menu.delegate = self
        menu.autoenablesItems = false
        menu.addItem(contentItem)

        installRootView(maxListHeight: 520)
        sizeHostingViewToFit()

        statusItem.menu = menu
        statusItem.button?.setAccessibilityLabel("Sonos")

        updateStatusIcon()
        observeStatusIcon()
    }

    private func installRootView(maxListHeight: CGFloat) {
        lastMaxListHeight = maxListHeight
        hostingView.rootView = PopoverView(store: store, updater: updater, maxListHeight: maxListHeight) { [weak self] height in
            self?.contentHeightDidChange(height)
        }
    }

    private func sizeHostingViewToFit() {
        hostingView.sizingOptions = .intrinsicContentSize
        let measured = ceil(hostingView.fittingSize.height)
        hostingView.sizingOptions = []
        if measured > 1 {
            contentHeight = measured
            hostingView.setFrameSize(NSSize(width: NativeMenuMetrics.shellWidth, height: measured))
        }
    }

    // MARK: Status icon

    private func updateStatusIcon() {
        let playing = store.anyPlaying
        guard lastAnyPlaying != playing else { return }
        lastAnyPlaying = playing
        statusItem.button?.image = playing ? activeIcon : idleIcon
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

    // MARK: NSMenuDelegate

    func menuWillOpen(_ menu: NSMenu) {
        let screen = statusItem.button?.window?.screen ?? NSScreen.main ?? NSScreen.screens[0]
        let available = screen.visibleFrame.height - 24
        let maxListHeight = max(160, min(520, available - NativeMenuMetrics.chromeHeightEstimate))
        if abs(maxListHeight - lastMaxListHeight) > 0.5 {
            installRootView(maxListHeight: maxListHeight)
            sizeHostingViewToFit()
        } else if contentHeight <= 1 {
            sizeHostingViewToFit()
        }

        store.startPolling()
        store.setMenuOpen(true)
        installKeyMonitor()
    }

    func menuDidClose(_ menu: NSMenu) {
        removeKeyMonitor()
        store.setMenuOpen(false)
        store.cancelDrag()
    }

    // MARK: Height fitting

    private func contentHeightDidChange(_ height: CGFloat) {
        let rounded = ceil(height)
        guard rounded.isFinite, rounded > 1, abs(contentHeight - rounded) > 0.5 else { return }
        contentHeight = rounded
        hostingView.setFrameSize(NSSize(width: NativeMenuMetrics.shellWidth, height: rounded))
    }

    // MARK: Keyboard shortcuts while menu is open

    private func installKeyMonitor() {
        removeKeyMonitor()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            guard mods == .command, let key = event.charactersIgnoringModifiers?.lowercased() else {
                return event
            }
            if key == "r" {
                Task { @MainActor in
                    await self.store.refresh(force: true)
                }
                return nil
            }
            if key == "q" {
                self.menu.cancelTracking()
                NSApplication.shared.terminate(nil)
                return nil
            }
            return event
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
    }

    // MARK: Inspection support

    var menuWindow: NSWindow? { hostingView.window }

    func openForInspection() {
        statusItem.button?.performClick(nil)
    }

    func close() {
        menu.cancelTracking()
    }
}
