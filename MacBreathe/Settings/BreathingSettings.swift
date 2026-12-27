import Foundation

/// Easing curve applied to the fade-in and fade-out ramps.
enum BreathingEasing: String, CaseIterable, Codable, Identifiable, Sendable {
    case perceptualSine
    case sine
    case linear

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .perceptualSine:
            return "Natural (LED)"
        case .sine:
            return "Smooth Sine"
        case .linear:
            return "Linear"
        }
    }

    var shortDescription: String {
        switch self {
        case .perceptualSine:
            return "Sine easing with gamma compensation for even perceived LED brightness."
        case .sine:
            return "Classic cosine ease-in/out with gentle pauses at peak and minimum."
        case .linear:
            return "Constant mathematical ramp between minimum and maximum."
        }
    }
}

/// Persistent user configuration for the keyboard breathing effect.
struct BreathingSettings: Codable, Equatable, Sendable {
    var minBrightness: Double = 0.0
    var maxBrightness: Double = 1.0
    var speedMultiplier: Double = 1.0
    var fadeInDuration: Double = 2.0
    var fadeOutDuration: Double = 2.0
    var easing: BreathingEasing = .perceptualSine

    // Smart controls
    var disableWhenIdle: Bool = true
    var idleTimeoutSeconds: Double = 120.0
    var pauseWhenLidClosed: Bool = true
    var suspendSystemIdleDim: Bool = true
    var disableAutoBrightnessWhileRunning: Bool = true
    var startOnLaunch: Bool = false

    // Engine tuning (Hz)
    var updateRateHz: Double = 30.0

    static let defaults = BreathingSettings()

    static let idleTimeoutOptions: [Double] = [30, 60, 120, 300, 600, 900]

    /// Effective fade-in duration after applying speed multiplier.
    var effectiveFadeIn: Double {
        let clamped = self.clamped()
        return clamped.fadeInDuration / clamped.speedMultiplier
    }

    /// Effective fade-out duration after applying speed multiplier.
    var effectiveFadeOut: Double {
        let clamped = self.clamped()
        return clamped.fadeOutDuration / clamped.speedMultiplier
    }

    /// Total duration of one full breath cycle (fade in + fade out).
    var effectiveCycleDuration: Double {
        effectiveFadeIn + effectiveFadeOut
    }

    /// Returns a sanitized copy with all values strictly within safe bounds.
    func clamped() -> BreathingSettings {
        var copy = self

        let safeMin = Self.clampFinite(copy.minBrightness, min: 0.0, max: 1.0, fallback: 0.0)
        let safeMax = Self.clampFinite(copy.maxBrightness, min: 0.0, max: 1.0, fallback: 1.0)
        copy.minBrightness = Swift.min(safeMin, safeMax)
        copy.maxBrightness = Swift.max(safeMin, safeMax)

        copy.speedMultiplier = Self.clampFinite(copy.speedMultiplier, min: 0.25, max: 4.0, fallback: 1.0)
        copy.fadeInDuration = Self.clampFinite(copy.fadeInDuration, min: 0.4, max: 10.0, fallback: 2.0)
        copy.fadeOutDuration = Self.clampFinite(copy.fadeOutDuration, min: 0.4, max: 10.0, fallback: 2.0)
        copy.idleTimeoutSeconds = Self.clampFinite(copy.idleTimeoutSeconds, min: 15.0, max: 3600.0, fallback: 120.0)
        copy.updateRateHz = Self.clampFinite(copy.updateRateHz, min: 10.0, max: 60.0, fallback: 30.0)

        return copy
    }

    private static func clampFinite(_ value: Double, min low: Double, max high: Double, fallback: Double) -> Double {
        guard value.isFinite else { return fallback }
        return Swift.max(low, Swift.min(high, value))
    }
}
