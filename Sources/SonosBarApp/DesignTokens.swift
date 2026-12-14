import AppKit
import SwiftUI

/// Geometry of the macOS 26/27 system menu extras (Sound, Wi-Fi, Bluetooth): one glass shell,
/// 13pt content on a 14pt inset, 11pt section labels, hairlines inset to the text column, and
/// menu rows on a 5pt plate inset at the bottom.
enum NativeMenuMetrics {
    static let shellWidth: CGFloat = 320
    static let shellCornerRadius: CGFloat = 18
    /// Leading/trailing inset of every text column.
    static let contentInset: CGFloat = 14
    /// Inset of hover plates (menu rows, drop highlights) from the shell edge.
    static let plateInset: CGFloat = 5
    static let plateCornerRadius: CGFloat = 8
    static let topInset: CGFloat = 12
    static let headerBottomGap: CGFloat = 8
    static let sectionVerticalPadding: CGFloat = 9
    static let separatorPadding: CGFloat = 5
    static let rowHeight: CGFloat = 24
    static let speakerRowHeight: CGFloat = 28
    static let speakerRowSpacing: CGFloat = 4
    /// The circular room badge (system menu device icon size).
    static let badgeSize: CGFloat = 26
    static let badgeTextGap: CGFloat = 9
    static let sliderWidth: CGFloat = 116
    /// Header, separators and footer: everything that is not the speaker list.
    static let chromeHeightEstimate: CGFloat = 120

    static var rowTextInset: CGFloat { contentInset - plateInset }
}

/// One cubic-bezier house curve plus critically damped springs.
enum SonosMotion {
    static func houseCurve(duration: TimeInterval) -> Animation {
        .timingCurve(0.22, 1, 0.36, 1, duration: duration)
    }

    static let settle = houseCurve(duration: 0.20)
    static let quickSettle = houseCurve(duration: 0.12)
    static let pressDown = houseCurve(duration: 0.10)

    static let reorder = Animation.spring(response: 0.32, dampingFraction: 1.0)
    static let dragNudge = Animation.spring(response: 0.24, dampingFraction: 1.0)
    static let dragSettle = Animation.spring(response: 0.30, dampingFraction: 1.0)
    static let valueSpring = Animation.spring(response: 0.30, dampingFraction: 1.0)
}

/// Hairline separator in system `separatorColor`, the same rule system menus draw.
struct NativeMenuSeparator: View {
    var body: some View {
        Rectangle()
            .fill(Color(nsColor: .separatorColor))
            .frame(height: 1)
            .frame(maxWidth: .infinity)
            .accessibilityHidden(true)
    }
}

/// Menu row label with a trailing shortcut or status stamp, as in system menus.
struct NativeMenuRowLabel: View {
    let title: String
    var trailing: String?

    var body: some View {
        HStack(spacing: 8) {
            Text(title)
            Spacer(minLength: 8)
            if let trailing {
                Text(trailing)
                    .font(.system(size: 13).monospacedDigit())
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
        }
    }
}

/// Full-width system menu row with a neutral hover plate, matching the bottom rows of the
/// Sound and Wi-Fi menus ("Sound Settings…").
struct NativeMenuRowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Row(configuration: configuration)
    }

    private struct Row: View {
        let configuration: Configuration
        @Environment(\.isEnabled) private var isEnabled
        @State private var isHovering = false

        var body: some View {
            configuration.label
                .font(.system(size: 13))
                .foregroundStyle(isEnabled ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                .lineLimit(1)
                .padding(.horizontal, NativeMenuMetrics.rowTextInset)
                .frame(maxWidth: .infinity, minHeight: NativeMenuMetrics.rowHeight, alignment: .leading)
                .contentShape(Rectangle())
                .background {
                    RoundedRectangle(cornerRadius: NativeMenuMetrics.plateCornerRadius, style: .continuous)
                        .fill(Color.primary.opacity(plateOpacity))
                }
                .onHover { isHovering = $0 }
        }

        private var plateOpacity: Double {
            guard isEnabled else { return 0 }
            if configuration.isPressed { return 0.14 }
            return isHovering ? 0.08 : 0
        }
    }
}

/// Borderless glyph button (transport, mute) with a small round hover plate.
struct GlyphButtonStyle: ButtonStyle {
    var size: CGFloat = 24

    func makeBody(configuration: Configuration) -> some View {
        GlyphBody(configuration: configuration, size: size)
    }

    private struct GlyphBody: View {
        let configuration: Configuration
        let size: CGFloat
        @Environment(\.isEnabled) private var isEnabled
        @State private var isHovering = false

        var body: some View {
            configuration.label
                .frame(width: size, height: size)
                .contentShape(Circle())
                .background {
                    Circle().fill(Color.primary.opacity(plateOpacity))
                }
                .onHover { isHovering = $0 }
        }

        private var plateOpacity: Double {
            guard isEnabled else { return 0 }
            if configuration.isPressed { return 0.16 }
            return isHovering ? 0.09 : 0
        }
    }
}

/// The filled circle system menus put behind a device or network glyph (Wi-Fi networks,
/// Bluetooth devices, Sound outputs): accent when active, a quiet fill otherwise.
struct MenuIconBadge: View {
    let systemName: String
    var isActive: Bool
    var size: CGFloat = NativeMenuMetrics.badgeSize
    var glyphSize: CGFloat = 12

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: glyphSize, weight: .medium))
            .foregroundStyle(isActive ? AnyShapeStyle(Color.white) : AnyShapeStyle(.primary))
            .frame(width: size, height: size)
            .background {
                Circle().fill(isActive ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(Color.primary.opacity(0.10)))
            }
            .animation(SonosMotion.settle, value: isActive)
    }
}

/// Compact capsule toggle pill for home theater TV audio options (Speech Enhancement, Night Sound)
/// shown on the trailing side of the TV Audio row. Matches `MenuIconBadge`'s active accent fill.
struct TVAudioToggleButton: View {
    let title: String
    let systemName: String
    let isOn: Bool
    let helpText: String
    let accessibilityText: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: systemName)
                    .font(.system(size: 10, weight: .semibold))
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(1)
            }
        }
        .buttonStyle(TVTogglePillButtonStyle(isOn: isOn))
        .help(helpText)
        .accessibilityLabel(accessibilityText)
        .accessibilityValue(isOn ? "On" : "Off")
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

private struct TVTogglePillButtonStyle: ButtonStyle {
    let isOn: Bool

    func makeBody(configuration: Configuration) -> some View {
        PillBody(configuration: configuration, isOn: isOn)
    }

    private struct PillBody: View {
        let configuration: Configuration
        let isOn: Bool
        @State private var isHovering = false

        var body: some View {
            configuration.label
                .foregroundStyle(isOn ? AnyShapeStyle(Color.white) : AnyShapeStyle(isHovering ? .primary : .secondary))
                .padding(.horizontal, 8)
                .frame(height: 22)
                .contentShape(Capsule())
                .background {
                    Capsule().fill(backgroundStyle)
                }
                .animation(SonosMotion.settle, value: isOn)
                .onHover { isHovering = $0 }
        }

        private var backgroundStyle: AnyShapeStyle {
            if isOn {
                return AnyShapeStyle(configuration.isPressed ? Color.accentColor.opacity(0.82) : Color.accentColor)
            }
            let opacity: Double = configuration.isPressed ? 0.16 : (isHovering ? 0.13 : 0.08)
            return AnyShapeStyle(Color.primary.opacity(opacity))
        }
    }
}
