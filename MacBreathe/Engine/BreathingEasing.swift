import Foundation

/// Active phase of the breathing cycle.
enum BreathPhase: String, Sendable {
    case inhaling = "Fade In"
    case exhaling = "Fade Out"
}

/// Output sample produced by `BreathingCurve`.
struct BreathSample: Sendable, Equatable {
    let brightness: Double
    let phase: BreathPhase
    /// Normalized position within the current phase (`0.0 ... 1.0`).
    let phaseProgress: Double
}

/// Pure, testable math for smooth keyboard backlight breathing curves.
enum BreathingCurve {
    /// Gamma exponent used for perceptual LED fading.
    /// MacBook keyboard PWM levels scale nearly linearly with normalized brightness,
    /// while human brightness perception is nonlinear.
    static let perceptualGamma: Double = 1.8

    /// Evaluates the normalized fade-in level (`0.0 ... 1.0`) for progress `t` (`0.0 ... 1.0`).
    static func normalizedFadeIn(progress t: Double, easing: BreathingEasing) -> Double {
        let clamped = max(0.0, min(1.0, t))
        switch easing {
        case .linear:
            return clamped
        case .sine:
            return 0.5 - 0.5 * cos(.pi * clamped)
        case .perceptualSine:
            let sine = 0.5 - 0.5 * cos(.pi * clamped)
            return pow(sine, perceptualGamma)
        }
    }

    /// Evaluates the normalized fade-out level (`1.0 ... 0.0`) as an exact mirror of fade-in.
    static func normalizedFadeOut(progress t: Double, easing: BreathingEasing) -> Double {
        let clamped = max(0.0, min(1.0, t))
        return normalizedFadeIn(progress: 1.0 - clamped, easing: easing)
    }

    /// Computes the target hardware brightness and phase at `elapsedInCycle` seconds.
    static func sample(
        elapsedInCycle: Double,
        fadeIn: Double,
        fadeOut: Double,
        minBrightness: Double,
        maxBrightness: Double,
        easing: BreathingEasing
    ) -> BreathSample {
        let safeFadeIn = max(0.05, fadeIn)
        let safeFadeOut = max(0.05, fadeOut)
        let total = safeFadeIn + safeFadeOut

        let wrapped = elapsedInCycle.truncatingRemainder(dividingBy: total)
        let position = wrapped < 0 ? wrapped + total : wrapped

        let low = min(minBrightness, maxBrightness)
        let high = max(minBrightness, maxBrightness)
        let span = high - low

        if position < safeFadeIn {
            let progress = position / safeFadeIn
            let normalized = normalizedFadeIn(progress: progress, easing: easing)
            return BreathSample(
                brightness: low + span * normalized,
                phase: .inhaling,
                phaseProgress: progress
            )
        } else {
            let progress = (position - safeFadeIn) / safeFadeOut
            let normalized = normalizedFadeOut(progress: progress, easing: easing)
            return BreathSample(
                brightness: low + span * normalized,
                phase: .exhaling,
                phaseProgress: progress
            )
        }
    }

    /// Finds the fade-in elapsed time whose curve value matches `currentBrightness`.
    /// Used when starting so the animation continues smoothly from the current LED level
    /// without a sudden jump. Returns `nil` when `currentBrightness` lies outside `[min, max]`.
    static func matchingFadeInTime(
        forBrightness currentBrightness: Double,
        fadeIn: Double,
        minBrightness: Double,
        maxBrightness: Double,
        easing: BreathingEasing
    ) -> Double? {
        let low = min(minBrightness, maxBrightness)
        let high = max(minBrightness, maxBrightness)
        let span = high - low

        guard span > 0.001 else { return 0.0 }
        guard currentBrightness >= low - 0.005, currentBrightness <= high + 0.005 else {
            return nil
        }

        let target = max(0.0, min(1.0, (currentBrightness - low) / span))
        if target <= 0.0001 { return 0.0 }
        if target >= 0.9999 { return fadeIn }

        // Binary search works uniformly across all monotonic easing functions.
        var lo = 0.0
        var hi = 1.0
        for _ in 0..<32 {
            let mid = 0.5 * (lo + hi)
            if normalizedFadeIn(progress: mid, easing: easing) < target {
                lo = mid
            } else {
                hi = mid
            }
        }
        return 0.5 * (lo + hi) * fadeIn
    }
}
