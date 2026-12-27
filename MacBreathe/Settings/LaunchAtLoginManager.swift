import Foundation
import Observation
import ServiceManagement

/// Manages optional Login Item registration using Apple's modern `SMAppService` API.
@MainActor
@Observable
final class LaunchAtLoginManager {
    private(set) var status: SMAppService.Status = .notRegistered
    private(set) var lastError: String?

    var isEnabled: Bool {
        status == .enabled
    }

    var statusDescription: String? {
        switch status {
        case .enabled:
            return nil
        case .requiresApproval:
            return "Approve MacBreathe in System Settings → General → Login Items."
        case .notFound:
            return "Move MacBreathe.app into /Applications to register Launch at Login."
        case .notRegistered:
            return nil
        @unknown default:
            return nil
        }
    }

    init() {
        refreshStatus()
    }

    func refreshStatus() {
        status = SMAppService.mainApp.status
    }

    func setEnabled(_ enabled: Bool) {
        lastError = nil
        do {
            if enabled {
                if SMAppService.mainApp.status != .enabled {
                    try SMAppService.mainApp.register()
                }
            } else {
                if SMAppService.mainApp.status == .enabled || SMAppService.mainApp.status == .requiresApproval {
                    try SMAppService.mainApp.unregister()
                }
            }
        } catch {
            lastError = error.localizedDescription
        }
        refreshStatus()
    }
}
