import Foundation
import Observation

/// Loads and persists `BreathingSettings` in `UserDefaults`.
@MainActor
@Observable
final class SettingsManager {
    private static let storageKey = "com.macbreathe.settings.v1"

    private let defaults: UserDefaults
    private var isLoading = false

    /// Called whenever `settings` changes so the coordinator can update the live engine.
    var onSettingsChanged: ((BreathingSettings) -> Void)?

    var settings: BreathingSettings {
        didSet {
            guard !isLoading else { return }
            let sanitized = settings.clamped()
            if sanitized != settings {
                settings = sanitized
                return
            }
            guard settings != oldValue else { return }
            save()
            onSettingsChanged?(settings)
        }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.settings = .defaults
        load()
    }

    func updateMinBrightness(_ value: Double) {
        var next = settings
        next.minBrightness = max(0.0, min(1.0, value))
        if next.minBrightness > next.maxBrightness {
            next.maxBrightness = next.minBrightness
        }
        settings = next
    }

    func updateMaxBrightness(_ value: Double) {
        var next = settings
        next.maxBrightness = max(0.0, min(1.0, value))
        if next.maxBrightness < next.minBrightness {
            next.minBrightness = next.maxBrightness
        }
        settings = next
    }

    func resetToDefaults() {
        settings = .defaults
    }

    private func load() {
        isLoading = true
        defer { isLoading = false }

        guard let data = defaults.data(forKey: Self.storageKey) else {
            settings = .defaults
            return
        }

        do {
            let decoded = try JSONDecoder().decode(BreathingSettings.self, from: data)
            settings = decoded.clamped()
        } catch {
            settings = .defaults
        }
    }

    private func save() {
        do {
            let data = try JSONEncoder().encode(settings)
            defaults.set(data, forKey: Self.storageKey)
        } catch {
            // Encoding a plain Codable struct should never fail; ignore safely.
        }
    }
}
