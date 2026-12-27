import SwiftUI

/// Live readout bar mirroring the actual hardware brightness value sent to CoreBrightness.
struct BreathingPreviewBar: View {
    let brightness: Double
    let minBrightness: Double
    let maxBrightness: Double
    let phase: BreathPhase
    let cycleDuration: Double
    let isBreathing: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label(
                    isBreathing ? phase.rawValue : "Hardware Level",
                    systemImage: isBreathing
                        ? (phase == .inhaling ? "arrow.up.right" : "arrow.down.right")
                        : "keyboard"
                )
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)

                Spacer()

                Text("\(Int((brightness * 100).rounded()))%")
                    .font(.caption.monospacedDigit().weight(.semibold))

                Text("•")
                    .font(.caption)
                    .foregroundStyle(.tertiary)

                Text(String(format: "%.1fs cycle", cycleDuration))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            GeometryReader { proxy in
                let width = proxy.size.width
                let clamped = max(0.0, min(1.0, brightness))
                let minX = max(0.0, min(1.0, minBrightness)) * width
                let maxX = max(0.0, min(1.0, maxBrightness)) * width

                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.primary.opacity(0.09))

                    // Highlight the configured [min, max] operating range.
                    Capsule()
                        .fill(Color.accentColor.opacity(0.18))
                        .frame(width: max(4, maxX - minX))
                        .offset(x: minX)

                    // Filled indicator matching the current brightness sent to the keyboard.
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [Color.accentColor.opacity(0.65), Color.accentColor],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: max(4, clamped * width))

                    // Min/max boundary ticks.
                    RoundedRectangle(cornerRadius: 1)
                        .fill(Color.primary.opacity(0.35))
                        .frame(width: 2, height: 10)
                        .offset(x: max(0, min(width - 2, minX)))

                    RoundedRectangle(cornerRadius: 1)
                        .fill(Color.primary.opacity(0.35))
                        .frame(width: 2, height: 10)
                        .offset(x: max(0, min(width - 2, maxX)))
                }
            }
            .frame(height: 8)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Keyboard backlight brightness")
            .accessibilityValue("\(Int((brightness * 100).rounded())) percent")
        }
        .padding(10)
        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}
