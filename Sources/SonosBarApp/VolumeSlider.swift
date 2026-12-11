import SwiftUI

/// Per-speaker volume: the system `Slider` (on macOS 26/27 the Liquid Glass slider with its
/// glass knob, the same control the Sound menu uses) with a mute glyph that tracks the level.
/// No hand-drawn track, no percentage readout: the knob is the value, and VoiceOver reads it.
struct VolumeControl: View {
    let speakerName: String
    let volume: Int
    let isMuted: Bool
    let onToggleMute: () -> Void
    let onChange: (Int) -> Void
    let onCommit: (Int) -> Void

    @State private var dragValue: Double?

    var body: some View {
        HStack(spacing: 3) {
            Button(action: onToggleMute) {
                Image(systemName: glyph)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(isMuted ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.secondary))
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 18, alignment: .center)
            }
            .buttonStyle(GlyphButtonStyle(size: 22))
            .help(isMuted ? "Unmute \(speakerName)" : "Mute \(speakerName)")
            .accessibilityLabel(isMuted ? "Unmute \(speakerName)" : "Mute \(speakerName)")

            Slider(value: binding, in: 0...100) { editing in
                if !editing, let dragValue {
                    onCommit(Int(dragValue.rounded()))
                    self.dragValue = nil
                }
            }
            .controlSize(.regular)
            .tint(Color.white.opacity(0.8))
            .environment(\.controlActiveState, .key)
            .opacity(isMuted ? 0.45 : 1)
            .frame(width: NativeMenuMetrics.sliderWidth)
            .accessibilityLabel("\(speakerName) volume")
            .accessibilityValue(isMuted ? "Muted" : "\(volume) percent")
            .help(isMuted ? "Muted" : "\(volume)%")
        }
        .animation(SonosMotion.settle, value: isMuted)
    }

    private var binding: Binding<Double> {
        Binding(
            get: { dragValue ?? Double(volume) },
            set: { newValue in
                dragValue = newValue
                onChange(Int(newValue.rounded()))
            }
        )
    }

    private var glyph: String {
        if isMuted { return "speaker.slash.fill" }
        if volume == 0 { return "speaker.fill" }
        if volume < 34 { return "speaker.wave.1.fill" }
        if volume < 67 { return "speaker.wave.2.fill" }
        return "speaker.wave.3.fill"
    }
}
