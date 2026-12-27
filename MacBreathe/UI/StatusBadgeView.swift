import SwiftUI

/// Compact pill displaying the current breathing state.
struct StatusBadgeView: View {
    let runState: BreathingRunState
    let isHardwareAvailable: Bool

    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(tintColor)
                .frame(width: 6, height: 6)
            Text(title)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(tintColor)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(tintColor.opacity(0.14), in: Capsule())
    }

    private var title: String {
        isHardwareAvailable ? runState.label : "Unavailable"
    }

    private var tintColor: Color {
        guard isHardwareAvailable else { return .red }
        switch runState {
        case .breathing:
            return .green
        case .stopped:
            return .secondary
        case .pausedByUser:
            return .orange
        case .pausedForIdle, .pausedForLidClosed, .pausedForSleep, .pausedForScreenSleep, .pausedForSessionInactive:
            return .yellow
        }
    }
}
