import SwiftUI

/// Primary menu bar popover view for MacBreathe.
struct MenuBarContentView: View {
    @Bindable var controller: AppController
    @State private var showSmartControls = false

    private var settings: BreathingSettings {
        controller.settingsManager.settings
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            headerSection

            if !controller.isHardwareAvailable {
                unavailableBanner
            }

            primaryControlsSection

            BreathingPreviewBar(
                brightness: controller.displayedBrightness,
                minBrightness: settings.minBrightness,
                maxBrightness: settings.maxBrightness,
                phase: controller.displayedPhase,
                cycleDuration: settings.effectiveCycleDuration,
                isBreathing: controller.runState.isEffectivelyActive
            )

            Divider()

            tuningSection

            Divider()

            smartControlsSection

            Divider()

            footerSection
        }
        .padding(14)
        .frame(width: 320)
        .onAppear {
            controller.isPopoverVisible = true
        }
        .onDisappear {
            controller.isPopoverVisible = false
        }
    }

    // MARK: - Sections

    private var headerSection: some View {
        HStack(spacing: 8) {
            Image(systemName: "keyboard.fill")
                .font(.title3)
                .foregroundStyle(controller.runState.isEffectivelyActive ? Color.accentColor : Color.secondary)

            VStack(alignment: .leading, spacing: 1) {
                Text("MacBreathe")
                    .font(.headline)
                Text("Backlight Breathing")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            StatusBadgeView(
                runState: controller.runState,
                isHardwareAvailable: controller.isHardwareAvailable
            )
        }
    }

    private var unavailableBanner: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Backlight Control Unavailable", systemImage: "exclamationmark.triangle.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.red)

            Text(controller.availabilityError ?? "Unable to connect to macOS CoreBrightness.")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Button("Retry Detection") {
                controller.refreshHardwareStatus()
            }
            .controlSize(.small)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private var primaryControlsSection: some View {
        HStack(spacing: 8) {
            Button {
                controller.toggleStartStop()
            } label: {
                Label(
                    controller.isSessionActive ? "Stop" : "Start Breathing",
                    systemImage: controller.isSessionActive ? "stop.fill" : "play.fill"
                )
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(controller.isSessionActive ? .red : .accentColor)
            .disabled(!controller.isHardwareAvailable && !controller.isSessionActive)
            .controlSize(.large)

            Button {
                controller.togglePauseResume()
            } label: {
                Label(
                    controller.isManuallyPaused ? "Resume" : "Pause",
                    systemImage: controller.isManuallyPaused ? "play.circle" : "pause.circle"
                )
            }
            .buttonStyle(.bordered)
            .disabled(!controller.canPauseOrResume)
            .controlSize(.large)
        }
    }

    private var tuningSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            labeledSlider(
                title: "Min Brightness",
                valueText: "\(Int((settings.minBrightness * 100).rounded()))%",
                value: Binding(
                    get: { settings.minBrightness },
                    set: { controller.settingsManager.updateMinBrightness($0) }
                ),
                range: 0.0...1.0
            )

            labeledSlider(
                title: "Max Brightness",
                valueText: "\(Int((settings.maxBrightness * 100).rounded()))%",
                value: Binding(
                    get: { settings.maxBrightness },
                    set: { controller.settingsManager.updateMaxBrightness($0) }
                ),
                range: 0.0...1.0
            )

            labeledSlider(
                title: "Speed",
                valueText: String(format: "%.2fx", settings.speedMultiplier),
                value: Binding(
                    get: { settings.speedMultiplier },
                    set: { controller.settingsManager.settings.speedMultiplier = $0 }
                ),
                range: 0.25...4.0
            )

            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text("Fade In")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(String(format: "%.1fs", settings.fadeInDuration))
                            .font(.caption.monospacedDigit())
                    }
                    Slider(
                        value: Binding(
                            get: { settings.fadeInDuration },
                            set: { controller.settingsManager.settings.fadeInDuration = $0 }
                        ),
                        in: 0.4...10.0
                    )
                    .controlSize(.small)
                }

                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text("Fade Out")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(String(format: "%.1fs", settings.fadeOutDuration))
                            .font(.caption.monospacedDigit())
                    }
                    Slider(
                        value: Binding(
                            get: { settings.fadeOutDuration },
                            set: { controller.settingsManager.settings.fadeOutDuration = $0 }
                        ),
                        in: 0.4...10.0
                    )
                    .controlSize(.small)
                }
            }

            HStack {
                Text("Curve")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Picker(
                    "Curve",
                    selection: Binding(
                        get: { settings.easing },
                        set: { controller.settingsManager.settings.easing = $0 }
                    )
                ) {
                    ForEach(BreathingEasing.allCases) { curve in
                        Text(curve.displayName).tag(curve)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .controlSize(.small)
            }
        }
    }

    private var smartControlsSection: some View {
        DisclosureGroup("Smart Controls & Login", isExpanded: $showSmartControls) {
            VStack(alignment: .leading, spacing: 8) {
                Toggle(
                    "Pause when Mac is idle",
                    isOn: Binding(
                        get: { settings.disableWhenIdle },
                        set: { controller.settingsManager.settings.disableWhenIdle = $0 }
                    )
                )

                if settings.disableWhenIdle {
                    HStack {
                        Text("Idle Timeout")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Picker(
                            "Idle Timeout",
                            selection: Binding(
                                get: { settings.idleTimeoutSeconds },
                                set: { controller.settingsManager.settings.idleTimeoutSeconds = $0 }
                            )
                        ) {
                            ForEach(BreathingSettings.idleTimeoutOptions, id: \.self) { seconds in
                                Text(formatTimeout(seconds)).tag(seconds)
                            }
                        }
                        .labelsHidden()
                        .controlSize(.small)
                    }
                }

                Toggle(
                    "Pause when lid closes",
                    isOn: Binding(
                        get: { settings.pauseWhenLidClosed },
                        set: { controller.settingsManager.settings.pauseWhenLidClosed = $0 }
                    )
                )

                Toggle(
                    "Disable auto-brightness while running",
                    isOn: Binding(
                        get: { settings.disableAutoBrightnessWhileRunning },
                        set: { controller.settingsManager.settings.disableAutoBrightnessWhileRunning = $0 }
                    )
                )

                Toggle(
                    "Suspend system idle dim while running",
                    isOn: Binding(
                        get: { settings.suspendSystemIdleDim },
                        set: { controller.settingsManager.settings.suspendSystemIdleDim = $0 }
                    )
                )

                Toggle(
                    "Start breathing on launch",
                    isOn: Binding(
                        get: { settings.startOnLaunch },
                        set: { controller.settingsManager.settings.startOnLaunch = $0 }
                    )
                )

                Toggle(
                    "Launch at login",
                    isOn: Binding(
                        get: { controller.launchAtLogin.isEnabled },
                        set: { controller.launchAtLogin.setEnabled($0) }
                    )
                )

                if let statusMsg = controller.launchAtLogin.lastError ?? controller.launchAtLogin.statusDescription {
                    Text(statusMsg)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                HStack {
                    Spacer()
                    Button("Reset Defaults") {
                        controller.settingsManager.resetToDefaults()
                    }
                    .controlSize(.small)
                    .buttonStyle(.link)
                }
            }
            .font(.caption)
            .padding(.top, 8)
        }
        .font(.caption.weight(.medium))
    }

    private var footerSection: some View {
        HStack {
            Text(hardwareSummary)
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.tertiary)
                .lineLimit(1)

            Spacer()

            Button("Quit") {
                controller.quitApp()
            }
            .keyboardShortcut("q", modifiers: .command)
            .controlSize(.small)
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
        }
    }

    // MARK: - Helpers

    private var hardwareSummary: String {
        guard let info = controller.deviceInfo else {
            return "No backlight detected"
        }
        let kind = info.isBuiltIn ? "Built-in" : "External"
        if let orig = controller.originalSnapshot {
            return "\(kind) • \(info.hexID) • Orig \(Int((orig.brightness * 100).rounded()))%"
        }
        return "\(kind) • \(info.hexID)"
    }

    private func labeledSlider(
        title: String,
        valueText: String,
        value: Binding<Double>,
        range: ClosedRange<Double>
    ) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Text(valueText)
                    .font(.caption.monospacedDigit())
            }
            Slider(value: value, in: range)
                .controlSize(.small)
        }
    }

    private func formatTimeout(_ seconds: Double) -> String {
        if seconds < 60 {
            return "\(Int(seconds))s"
        }
        let mins = Int(seconds / 60)
        return "\(mins)m"
    }
}
