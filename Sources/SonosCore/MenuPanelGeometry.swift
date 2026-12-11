import CoreGraphics

/// Placement and resizing math for the menu bar panel, in AppKit screen coordinates
/// (origin bottom-left). Pure, so the "top edge never moves" and "never off-screen" rules
/// are unit-testable without a window server.
public enum MenuPanelGeometry {
    /// Gap between the bottom of the menu bar and the panel's top edge, as with the system's
    /// own Liquid Glass menu extras (Sound, Wi-Fi, Control Center).
    public static let gapBelowMenuBar: CGFloat = 5
    /// Minimum distance kept from the screen's left/right/bottom edges.
    public static let screenMargin: CGFloat = 8

    /// The panel frame for a content size, left-aligned under the status item like the
    /// system menu extras, shifted inward if it would run off the screen's right edge.
    public static func frame(
        contentSize: CGSize,
        statusItemFrame: CGRect,
        screenFrame: CGRect,
        visibleFrame: CGRect
    ) -> CGRect {
        let top = min(statusItemFrame.minY, visibleFrame.maxY) - gapBelowMenuBar
        let height = clampedHeight(contentSize.height, top: top, visibleFrame: visibleFrame)
        let width = min(contentSize.width, screenFrame.width - 2 * screenMargin)
        var x = statusItemFrame.minX
        x = min(x, screenFrame.maxX - screenMargin - width)
        x = max(x, screenFrame.minX + screenMargin)
        return CGRect(x: x, y: top - height, width: width, height: height).integral
    }

    /// The largest height the panel may take below `top` on this screen.
    public static func maxHeight(top: CGFloat, visibleFrame: CGRect) -> CGFloat {
        max(top - visibleFrame.minY - screenMargin, 0)
    }

    /// `current` resized to `height`, with its top edge (`maxY`) pinned. Returns nil when
    /// nothing would change, so callers never issue a no-op `setFrame`.
    public static func resized(current: CGRect, toHeight height: CGFloat, visibleFrame: CGRect) -> CGRect? {
        let target = clampedHeight(height, top: current.maxY, visibleFrame: visibleFrame).rounded()
        guard target > 0, abs(target - current.height) > 0.5 else { return nil }
        return CGRect(x: current.minX, y: current.maxY - target, width: current.width, height: target)
    }

    private static func clampedHeight(_ height: CGFloat, top: CGFloat, visibleFrame: CGRect) -> CGFloat {
        min(max(height, 1), maxHeight(top: top, visibleFrame: visibleFrame))
    }
}
