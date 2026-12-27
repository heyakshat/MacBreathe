import Foundation

/// Drives the hardware keyboard backlight breathing animation on a dedicated
/// serial dispatch queue so CoreBrightness IPC never blocks the SwiftUI main thread.
///
/// Key design properties:
/// - Uses monotonic uptime (`ProcessInfo.processInfo.systemUptime`) instead of
///   accumulating timer deltas, preventing drift and sudden jumps.
/// - Smoothly ramps from the current hardware brightness when starting or resuming
///   from outside `[minBrightness, maxBrightness]`.
/// - Re-anchors phase smoothly when the user drags speed/duration sliders live.
/// - Cancels its `DispatchSourceTimer` completely when paused or stopped (0% CPU).
/// - Suppresses redundant IPC writes when the rounded brightness delta is negligible.
final class BreathingEngine: @unchecked Sendable {
    typealias SampleHandler = @Sendable (BreathSample) -> Void

    private static let rampDurationSeconds: Double = 0.35
    private static let minimumWriteDelta: Float = 0.002
    private static let uiSampleIntervalSeconds: Double = 1.0 / 15.0

    private let controller: any KeyboardBacklightControlling
    private let queue = DispatchQueue(label: "com.macbreathe.engine", qos: .userInteractive)

    // All state below is strictly confined to `queue`.
    private var timer: DispatchSourceTimer?
    private var isRunning = false
    private var settings: BreathingSettings = .defaults
    private var cycleStartTime: Double = 0.0
    private var pausedCyclePosition: Double?
    private var lastSentBrightness: Float?
    private var lastPhase: BreathPhase = .inhaling
    private var lastUISampleTime: Double = 0.0
    private var emitSamples = false

    // Optional short linear/sine ramp before looping so starts/resumes never flash.
    private var rampStartTime: Double = 0.0
    private var rampDuration: Double = 0.0
    private var rampFromBrightness: Double = 0.0
    private var rampToBrightness: Double = 0.0
    private var postRampCyclePosition: Double = 0.0

    private var onSample: SampleHandler?

    init(controller: any KeyboardBacklightControlling) {
        self.controller = controller
    }

    deinit {
        stopAndWait()
    }

    func setSampleHandler(_ handler: SampleHandler?) {
        queue.async {
            self.onSample = handler
        }
    }

    /// Toggles whether live preview samples are forwarded to the UI.
    /// Disabling this while the menu bar popover is closed cuts unnecessary wakeups.
    func setEmitSamples(_ enabled: Bool) {
        queue.async {
            self.emitSamples = enabled
            if enabled && self.isRunning, let last = self.lastSentBrightness {
                self.onSample?(BreathSample(brightness: Double(last), phase: self.lastPhase, phaseProgress: 0.0))
            }
        }
    }

    /// Starts breathing smoothly from `currentBrightness` (or resumes from `pausedCyclePosition` when `preservePausePhase` is true).
    func start(
        settings rawSettings: BreathingSettings,
        currentBrightness: Float?,
        preservePausePhase: Bool = false
    ) {
        let safeSettings = rawSettings.clamped()
        queue.async {
            self.settings = safeSettings
            let now = ProcessInfo.processInfo.systemUptime
            let fadeIn = safeSettings.effectiveFadeIn
            let fadeOut = safeSettings.effectiveFadeOut
            let current = currentBrightness.map { Double(max(0.0, min(1.0, $0))) }

            let targetPosition: Double
            if preservePausePhase, let saved = self.pausedCyclePosition {
                let total = max(0.1, fadeIn + fadeOut)
                targetPosition = saved.truncatingRemainder(dividingBy: total)
            } else if let current,
                      let matched = BreathingCurve.matchingFadeInTime(
                          forBrightness: current,
                          fadeIn: fadeIn,
                          minBrightness: safeSettings.minBrightness,
                          maxBrightness: safeSettings.maxBrightness,
                          easing: safeSettings.easing
                      ) {
                targetPosition = matched
            } else {
                targetPosition = 0.0
            }

            let targetSample = BreathingCurve.sample(
                elapsedInCycle: targetPosition,
                fadeIn: fadeIn,
                fadeOut: fadeOut,
                minBrightness: safeSettings.minBrightness,
                maxBrightness: safeSettings.maxBrightness,
                easing: safeSettings.easing
            )

            // Ramp smoothly if the current hardware level differs notably from the cycle entry point.
            if let current, abs(current - targetSample.brightness) > 0.025 {
                self.rampStartTime = now
                self.rampDuration = Self.rampDurationSeconds
                self.rampFromBrightness = current
                self.rampToBrightness = targetSample.brightness
                self.postRampCyclePosition = targetPosition
            } else {
                self.rampDuration = 0.0
                self.cycleStartTime = now - targetPosition
            }

            self.pausedCyclePosition = nil
            self.lastSentBrightness = nil
            self.lastUISampleTime = 0.0
            self.isRunning = true

            self.recreateTimerLocked(updateRateHz: safeSettings.updateRateHz)
            self.tickLocked(now: now)
        }
    }

    /// Updates parameters while running without jumping the brightness phase.
    func updateSettings(_ rawSettings: BreathingSettings) {
        let safeSettings = rawSettings.clamped()
        queue.async {
            let oldSettings = self.settings
            let now = ProcessInfo.processInfo.systemUptime

            if self.isRunning && self.rampDuration <= 0.0 {
                let oldFadeIn = oldSettings.effectiveFadeIn
                let oldFadeOut = oldSettings.effectiveFadeOut
                let oldTotal = max(0.1, oldFadeIn + oldFadeOut)
                let elapsed = (now - self.cycleStartTime).truncatingRemainder(dividingBy: oldTotal)
                let normalizedPos = elapsed < 0 ? elapsed + oldTotal : elapsed

                let newFadeIn = safeSettings.effectiveFadeIn
                let newFadeOut = safeSettings.effectiveFadeOut

                // Preserve proportional position inside the active phase so duration/speed edits feel seamless.
                let newPosition: Double
                if normalizedPos < oldFadeIn {
                    let phaseProgress = normalizedPos / max(0.05, oldFadeIn)
                    newPosition = phaseProgress * newFadeIn
                } else {
                    let phaseProgress = (normalizedPos - oldFadeIn) / max(0.05, oldFadeOut)
                    newPosition = newFadeIn + phaseProgress * newFadeOut
                }
                self.cycleStartTime = now - newPosition
            }

            let rateChanged = abs(oldSettings.updateRateHz - safeSettings.updateRateHz) > 0.5
            self.settings = safeSettings

            if self.isRunning && rateChanged {
                self.recreateTimerLocked(updateRateHz: safeSettings.updateRateHz)
            }
        }
    }

    /// Freezes the animation at the current phase and cancels the timer (0% CPU).
    func pause(keepPhase: Bool) {
        queue.async {
            guard self.isRunning else { return }
            let now = ProcessInfo.processInfo.systemUptime
            if keepPhase {
                if self.rampDuration > 0.0 {
                    self.pausedCyclePosition = self.postRampCyclePosition
                } else {
                    let total = max(0.1, self.settings.effectiveCycleDuration)
                    let raw = (now - self.cycleStartTime).truncatingRemainder(dividingBy: total)
                    self.pausedCyclePosition = raw < 0 ? raw + total : raw
                }
            } else {
                self.pausedCyclePosition = nil
            }
            self.cancelTimerLocked()
            self.isRunning = false
            self.rampDuration = 0.0
        }
    }

    /// Stops the animation asynchronously and clears saved pause phase.
    func stop() {
        queue.async {
            self.cancelTimerLocked()
            self.isRunning = false
            self.pausedCyclePosition = nil
            self.lastSentBrightness = nil
            self.rampDuration = 0.0
        }
    }

    /// Stops the animation synchronously so callers can immediately restore original
    /// hardware brightness without a trailing tick overwriting it.
    func stopAndWait() {
        queue.sync {
            self.cancelTimerLocked()
            self.isRunning = false
            self.pausedCyclePosition = nil
            self.lastSentBrightness = nil
            self.rampDuration = 0.0
        }
    }

    // MARK: - Private (queue-confined)

    private func recreateTimerLocked(updateRateHz: Double) {
        cancelTimerLocked()

        let intervalSeconds = 1.0 / max(10.0, min(60.0, updateRateHz))
        let timer = DispatchSource.makeTimerSource(flags: [], queue: queue)
        let interval = DispatchTimeInterval.nanoseconds(Int(intervalSeconds * 1_000_000_000))
        // Small leeway lets macOS coalesce CPU wakeups for low energy impact.
        let leeway = DispatchTimeInterval.milliseconds(4)

        timer.schedule(deadline: .now() + interval, repeating: interval, leeway: leeway)
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            self.tickLocked(now: ProcessInfo.processInfo.systemUptime)
        }
        timer.resume()
        self.timer = timer
    }

    private func cancelTimerLocked() {
        timer?.cancel()
        timer = nil
    }

    private func tickLocked(now: Double) {
        guard isRunning else { return }

        let currentSample: BreathSample
        if rampDuration > 0.0 {
            let progress = min(1.0, max(0.0, (now - rampStartTime) / rampDuration))
            let eased = 0.5 - 0.5 * cos(.pi * progress)
            let value = rampFromBrightness + (rampToBrightness - rampFromBrightness) * eased
            let phase: BreathPhase = rampToBrightness >= rampFromBrightness ? .inhaling : .exhaling
            currentSample = BreathSample(brightness: value, phase: phase, phaseProgress: progress)

            if progress >= 1.0 {
                rampDuration = 0.0
                cycleStartTime = now - postRampCyclePosition
            }
        } else {
            currentSample = BreathingCurve.sample(
                elapsedInCycle: now - cycleStartTime,
                fadeIn: settings.effectiveFadeIn,
                fadeOut: settings.effectiveFadeOut,
                minBrightness: settings.minBrightness,
                maxBrightness: settings.maxBrightness,
                easing: settings.easing
            )
        }

        let targetFloat = Float(max(0.0, min(1.0, currentSample.brightness)))
        let isBoundary = abs(currentSample.brightness - settings.minBrightness) < 0.001
            || abs(currentSample.brightness - settings.maxBrightness) < 0.001
        let delta = lastSentBrightness.map { abs(targetFloat - $0) } ?? .infinity

        if delta >= Self.minimumWriteDelta || (isBoundary && delta >= 0.0005) {
            let ok = controller.setBrightness(targetFloat, commit: false)
            if ok {
                lastSentBrightness = targetFloat
            }
        }

        lastPhase = currentSample.phase

        if emitSamples && (now - lastUISampleTime >= Self.uiSampleIntervalSeconds) {
            lastUISampleTime = now
            onSample?(currentSample)
        }
    }
}
