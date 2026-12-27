import AppKit
import Foundation
import Observation

/// High-level state of the breathing session shown in the UI and menu bar icon.
enum BreathingRunState: Equatable, Sendable {
    case stopped
    case breathing
    case pausedByUser
    case pausedForIdle
    case pausedForLidClosed
    case pausedForSleep
    case pausedForScreenSleep
    case pausedForSessionInactive

    var label: String {
        switch self {
        case .stopped: return "Stopped"
        case .breathing: return "Breathing"
        case .pausedByUser: return "Paused"
        case .pausedForIdle: return "Idle Pause"
        case .pausedForLidClosed: return "Lid Closed"
        case .pausedForSleep: return "Sleeping"
        case .pausedForScreenSleep: return "Display Off"
        case .pausedForSessionInactive: return "Session Locked"
        }
    }

    var isEffectivelyActive: Bool {
        self == .breathing
    }

    var isPaused: Bool {
        switch self {
        case .stopped, .breathing: return false
        default: return true
        }
    }
}

/// Reasons that can temporarily pause an active breathing session.
/// Tracking them as a set guarantees overlapping events (e.g., lid closed + sleep + idle)
/// never accidentally resume breathing before every blocking condition clears.
private enum PauseReason: Hashable {
    case user
    case idle
    case lidClosed
    case systemSleep
    case screenSleep
    case sessionInactive
}

/// Coordinates hardware access, animation engine, settings, power/lid/idle monitoring,
/// and safe brightness restoration on stop or exit.
@MainActor
@Observable
final class AppController {
    let settingsManager: SettingsManager
    let launchAtLogin: LaunchAtLoginManager

    private let hardware: any KeyboardBacklightControlling
    private let engine: BreathingEngine
    private let powerMonitor: SystemPowerMonitor

    private(set) var isSessionActive = false
    private(set) var isHardwareAvailable = false
    private(set) var deviceInfo: BacklightDeviceInfo?
    private(set) var availabilityError: String?
    private(set) var originalSnapshot: BacklightSnapshot?

    /// Live readout updated only while the menu bar popover is visible.
    private(set) var displayedBrightness: Double = 0.0
    private(set) var displayedPhase: BreathPhase = .inhaling

    private var pauseReasons: Set<PauseReason> = []
    private var idleCheckTimer: Timer?
    private var wakeResumeTask: Task<Void, Never>?
    private var didPrepareForTermination = false
    private var hasAppliedAutoBrightnessOverride = false
    private var hasAppliedIdleDimOverride = false

    init(
        hardware: (any KeyboardBacklightControlling)? = nil,
        settingsManager: SettingsManager? = nil,
        launchAtLogin: LaunchAtLoginManager? = nil
    ) {
        let resolvedHardware = hardware ?? CoreBrightnessController()
        let resolvedSettings = settingsManager ?? SettingsManager()
        let resolvedLaunch = launchAtLogin ?? LaunchAtLoginManager()

        self.hardware = resolvedHardware
        self.settingsManager = resolvedSettings
        self.launchAtLogin = resolvedLaunch
        self.engine = BreathingEngine(controller: resolvedHardware)
        self.powerMonitor = SystemPowerMonitor()

        refreshHardwareStatus()
        if let current = resolvedHardware.readBrightness() {
            displayedBrightness = Double(current)
        }

        self.engine.setSampleHandler { [weak self] sample in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.displayedBrightness = sample.brightness
                self.displayedPhase = sample.phase
            }
        }

        self.settingsManager.onSettingsChanged = { [weak self] updated in
            self?.handleSettingsChanged(updated)
        }

        self.powerMonitor.onEvent = { [weak self] event in
            self?.handlePowerEvent(event)
        }
        self.powerMonitor.start()

        if resolvedSettings.settings.startOnLaunch && isHardwareAvailable {
            start()
        }
    }

    var runState: BreathingRunState {
        guard isSessionActive else { return .stopped }
        if pauseReasons.contains(.user) { return .pausedByUser }
        if pauseReasons.contains(.systemSleep) { return .pausedForSleep }
        if pauseReasons.contains(.lidClosed) { return .pausedForLidClosed }
        if pauseReasons.contains(.screenSleep) { return .pausedForScreenSleep }
        if pauseReasons.contains(.sessionInactive) { return .pausedForSessionInactive }
        if pauseReasons.contains(.idle) { return .pausedForIdle }
        return .breathing
    }

    var menuBarSymbolName: String {
        if !isHardwareAvailable {
            return "exclamationmark.triangle"
        }
        switch runState {
        case .breathing:
            return "keyboard.fill"
        case .stopped:
            return "keyboard"
        default:
            return "pause.circle"
        }
    }

    var canPauseOrResume: Bool {
        isSessionActive
    }

    var isManuallyPaused: Bool {
        pauseReasons.contains(.user)
    }

    var isPopoverVisible: Bool = false {
        didSet {
            engine.setEmitSamples(isPopoverVisible)
            if isPopoverVisible && !runState.isEffectivelyActive, let current = hardware.readBrightness() {
                displayedBrightness = Double(current)
            }
            if isPopoverVisible {
                launchAtLogin.refreshStatus()
            }
        }
    }

    // MARK: - User Actions

    func refreshHardwareStatus() {
        _ = hardware.refreshDevice()
        isHardwareAvailable = hardware.isAvailable
        deviceInfo = hardware.deviceInfo
        availabilityError = hardware.availabilityError
    }

    func toggleStartStop() {
        if isSessionActive {
            stop()
        } else {
            start()
        }
    }

    func start() {
        refreshHardwareStatus()
        guard isHardwareAvailable else { return }
        guard !isSessionActive else { return }

        // Capture the user's current keyboard brightness and flags right before breathing begins.
        if let snapshot = hardware.readSnapshot() {
            originalSnapshot = snapshot
            displayedBrightness = Double(snapshot.brightness)
        } else {
            originalSnapshot = nil
        }

        isSessionActive = true
        pauseReasons.removeAll()

        if settingsManager.settings.pauseWhenLidClosed && powerMonitor.isLidClosed() {
            pauseReasons.insert(.lidClosed)
        }

        if pauseReasons.isEmpty {
            beginActiveBreathing(preservePausePhase: false)
        }
        reconfigureIdleTimer()
    }

    func stop() {
        wakeResumeTask?.cancel()
        wakeResumeTask = nil
        stopIdleTimer()

        engine.stopAndWait()
        isSessionActive = false
        pauseReasons.removeAll()

        restoreOriginalHardwareState()
        originalSnapshot = nil

        if let current = hardware.readBrightness() {
            displayedBrightness = Double(current)
        }
    }

    func togglePauseResume() {
        guard isSessionActive else { return }
        if pauseReasons.contains(.user) {
            pauseReasons.remove(.user)
            if pauseReasons.isEmpty {
                beginActiveBreathing(preservePausePhase: true)
            }
        } else {
            let wasBreathing = pauseReasons.isEmpty
            pauseReasons.insert(.user)
            if wasBreathing {
                // Manual pause freezes brightness right where it is so Resume picks up smoothly.
                engine.pause(keepPhase: true)
            }
        }
    }

    func quitApp() {
        prepareForTermination()
        NSApplication.shared.terminate(nil)
    }

    /// Idempotent cleanup called from AppDelegate termination hook and POSIX signals.
    func prepareForTermination() {
        guard !didPrepareForTermination else { return }
        didPrepareForTermination = true

        wakeResumeTask?.cancel()
        wakeResumeTask = nil
        stopIdleTimer()
        powerMonitor.stop()

        engine.stopAndWait()
        if isSessionActive || originalSnapshot != nil {
            restoreOriginalHardwareState()
            originalSnapshot = nil
        }
        isSessionActive = false
        pauseReasons.removeAll()
    }

    // MARK: - Internal Coordination

    private func beginActiveBreathing(preservePausePhase: Bool) {
        let settings = settingsManager.settings
        applyHardwareOverrides(for: settings)
        let current = hardware.readBrightness()
        engine.start(
            settings: settings,
            currentBrightness: current,
            preservePausePhase: preservePausePhase
        )
    }

    private func applyHardwareOverrides(for settings: BreathingSettings) {
        if settings.disableAutoBrightnessWhileRunning {
            if hardware.setAutoBrightness(enabled: false) {
                hasAppliedAutoBrightnessOverride = true
            }
        }
        if settings.suspendSystemIdleDim {
            if hardware.setIdleDimmingSuspended(true) {
                hasAppliedIdleDimOverride = true
            }
        }
    }

    private func releaseHardwareOverridesAndRestoreBrightness() {
        guard let snapshot = originalSnapshot else { return }
        hardware.setBrightness(snapshot.brightness, commit: true)
        if hasAppliedAutoBrightnessOverride {
            _ = hardware.setAutoBrightness(enabled: snapshot.autoBrightnessEnabled ?? true)
            hasAppliedAutoBrightnessOverride = false
        }
        if hasAppliedIdleDimOverride {
            _ = hardware.setIdleDimmingSuspended(snapshot.idleDimmingSuspended ?? false)
            hasAppliedIdleDimOverride = false
        }
    }

    private func restoreOriginalHardwareState() {
        if let snapshot = originalSnapshot {
            hardware.restore(snapshot: snapshot)
            hasAppliedAutoBrightnessOverride = false
            hasAppliedIdleDimOverride = false
        } else {
            if hasAppliedAutoBrightnessOverride {
                _ = hardware.setAutoBrightness(enabled: true)
                hasAppliedAutoBrightnessOverride = false
            }
            if hasAppliedIdleDimOverride {
                _ = hardware.setIdleDimmingSuspended(false)
                hasAppliedIdleDimOverride = false
            }
        }
    }

    private func handleSettingsChanged(_ settings: BreathingSettings) {
        guard isSessionActive else { return }

        // Synchronize live hardware overrides if toggles changed mid-session.
        if runState == .breathing {
            if settings.disableAutoBrightnessWhileRunning && !hasAppliedAutoBrightnessOverride {
                hasAppliedAutoBrightnessOverride = hardware.setAutoBrightness(enabled: false)
            } else if !settings.disableAutoBrightnessWhileRunning && hasAppliedAutoBrightnessOverride {
                let restoreVal = originalSnapshot?.autoBrightnessEnabled ?? true
                _ = hardware.setAutoBrightness(enabled: restoreVal)
                hasAppliedAutoBrightnessOverride = false
            }

            if settings.suspendSystemIdleDim && !hasAppliedIdleDimOverride {
                hasAppliedIdleDimOverride = hardware.setIdleDimmingSuspended(true)
            } else if !settings.suspendSystemIdleDim && hasAppliedIdleDimOverride {
                let restoreVal = originalSnapshot?.idleDimmingSuspended ?? false
                _ = hardware.setIdleDimmingSuspended(restoreVal)
                hasAppliedIdleDimOverride = false
            }
        }

        if !settings.disableWhenIdle && pauseReasons.contains(.idle) {
            clearAutoPauseReason(.idle)
        }

        if !settings.pauseWhenLidClosed && pauseReasons.contains(.lidClosed) {
            clearAutoPauseReason(.lidClosed)
        } else if settings.pauseWhenLidClosed && powerMonitor.isLidClosed() {
            addAutoPauseReason(.lidClosed)
        }

        reconfigureIdleTimer()
        engine.updateSettings(settings)
    }

    private func addAutoPauseReason(_ reason: PauseReason) {
        guard isSessionActive else { return }
        let wasActive = pauseReasons.isEmpty
        pauseReasons.insert(reason)
        if wasActive {
            engine.pause(keepPhase: true)
            // Release overrides and restore baseline brightness so macOS power/idle policies behave normally.
            releaseHardwareOverridesAndRestoreBrightness()
        }
    }

    private func clearAutoPauseReason(_ reason: PauseReason) {
        guard pauseReasons.remove(reason) != nil else { return }
        guard isSessionActive, pauseReasons.isEmpty else { return }
        beginActiveBreathing(preservePausePhase: true)
    }

    private func handlePowerEvent(_ event: SystemPowerEvent) {
        switch event {
        case .willSleep:
            wakeResumeTask?.cancel()
            addAutoPauseReason(.systemSleep)

        case .didWake:
            // Give `corebrightnessd` and HID a short settle window after wake before touching hardware.
            wakeResumeTask?.cancel()
            wakeResumeTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(800))
                guard !Task.isCancelled, let self else { return }
                self.refreshHardwareStatus()
                if self.settingsManager.settings.pauseWhenLidClosed && self.powerMonitor.isLidClosed() {
                    self.pauseReasons.insert(.lidClosed)
                } else {
                    self.pauseReasons.remove(.lidClosed)
                }
                self.clearAutoPauseReason(.systemSleep)
            }

        case .screensDidSleep:
            addAutoPauseReason(.screenSleep)

        case .screensDidWake:
            clearAutoPauseReason(.screenSleep)

        case .sessionDidResignActive:
            addAutoPauseReason(.sessionInactive)

        case .sessionDidBecomeActive:
            clearAutoPauseReason(.sessionInactive)

        case .lidStateChanged(let isClosed):
            guard settingsManager.settings.pauseWhenLidClosed else { return }
            if isClosed {
                addAutoPauseReason(.lidClosed)
            } else {
                clearAutoPauseReason(.lidClosed)
            }
        }
    }

    private func reconfigureIdleTimer() {
        stopIdleTimer()
        guard isSessionActive && settingsManager.settings.disableWhenIdle else { return }

        // Low-frequency check (every 2s) only runs while active and idle detection is enabled.
        let timer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.evaluateIdleState()
            }
        }
        timer.tolerance = 0.5
        idleCheckTimer = timer
    }

    private func stopIdleTimer() {
        idleCheckTimer?.invalidate()
        idleCheckTimer = nil
    }

    private func evaluateIdleState() {
        guard isSessionActive, settingsManager.settings.disableWhenIdle else { return }
        let idleSeconds = SystemPowerMonitor.systemIdleSeconds()
        let threshold = settingsManager.settings.idleTimeoutSeconds

        if idleSeconds >= threshold {
            addAutoPauseReason(.idle)
        } else if pauseReasons.contains(.idle) {
            clearAutoPauseReason(.idle)
        }
    }
}
