import AppKit
import CoreGraphics
import Foundation
import IOKit

/// Events emitted by `SystemPowerMonitor` on the main actor.
enum SystemPowerEvent: Sendable {
    case willSleep
    case didWake
    case screensDidSleep
    case screensDidWake
    case sessionDidResignActive
    case sessionDidBecomeActive
    case lidStateChanged(isClosed: Bool)
}

/// Monitors sleep/wake, display sleep, active session changes, lid-close (clamshell)
/// transitions via IOKit interest notifications, and system input idle duration.
@MainActor
final class SystemPowerMonitor {
    var onEvent: ((SystemPowerEvent) -> Void)?

    private var workspaceObservers: [NSObjectProtocol] = []
    private var clamshellObserver: IOKitClamshellObserver?

    func start() {
        guard workspaceObservers.isEmpty else { return }

        let center = NSWorkspace.shared.notificationCenter
        let mappings: [(Notification.Name, SystemPowerEvent)] = [
            (NSWorkspace.willSleepNotification, .willSleep),
            (NSWorkspace.didWakeNotification, .didWake),
            (NSWorkspace.screensDidSleepNotification, .screensDidSleep),
            (NSWorkspace.screensDidWakeNotification, .screensDidWake),
            (NSWorkspace.sessionDidResignActiveNotification, .sessionDidResignActive),
            (NSWorkspace.sessionDidBecomeActiveNotification, .sessionDidBecomeActive)
        ]

        for (name, event) in mappings {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.onEvent?(event)
                }
            }
            workspaceObservers.append(token)
        }

        clamshellObserver = IOKitClamshellObserver { [weak self] isClosed in
            self?.onEvent?(.lidStateChanged(isClosed: isClosed))
        }
    }

    func stop() {
        let center = NSWorkspace.shared.notificationCenter
        for token in workspaceObservers {
            center.removeObserver(token)
        }
        workspaceObservers.removeAll()
        clamshellObserver?.stop()
        clamshellObserver = nil
    }

    /// Reads the live MacBook lid state (`AppleClamshellState`) directly from `IOPMrootDomain`.
    /// Returns `false` on desktop Macs that have no clamshell sensor.
    func isLidClosed() -> Bool {
        IOKitClamshellObserver.readCurrentLidClosedState()
    }

    /// Returns seconds since the last keyboard, mouse, or trackpad input event.
    /// Does NOT require Accessibility or Input Monitoring permissions.
    static func systemIdleSeconds() -> TimeInterval {
        guard let anyInputEvent = CGEventType(rawValue: ~0) else {
            return 0
        }
        let seconds = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyInputEvent)
        return seconds.isFinite && seconds >= 0 ? seconds : 0
    }
}

/// Bridges IOKit's C interest notification callback cleanly onto the main queue.
@MainActor
private final class IOKitClamshellObserver {
    nonisolated(unsafe) private var notificationPort: IONotificationPortRef?
    nonisolated(unsafe) private var interestNotification: io_object_t = IO_OBJECT_NULL
    nonisolated(unsafe) private var rootDomainService: io_service_t = IO_OBJECT_NULL
    private var lastKnownClosed: Bool?
    private let onChange: @MainActor (Bool) -> Void

    init(onChange: @escaping @MainActor (Bool) -> Void) {
        self.onChange = onChange
        self.lastKnownClosed = Self.readCurrentLidClosedState()
        registerInterestNotification()
    }

    deinit {
        releaseHandles()
    }

    func stop() {
        releaseHandles()
    }

    nonisolated private func releaseHandles() {
        if interestNotification != IO_OBJECT_NULL {
            IOObjectRelease(interestNotification)
            interestNotification = IO_OBJECT_NULL
        }
        if let port = notificationPort {
            IONotificationPortDestroy(port)
            notificationPort = nil
        }
        if rootDomainService != IO_OBJECT_NULL {
            IOObjectRelease(rootDomainService)
            rootDomainService = IO_OBJECT_NULL
        }
    }

    static func readCurrentLidClosedState() -> Bool {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard service != IO_OBJECT_NULL else { return false }
        defer { IOObjectRelease(service) }
        return readClamshellProperty(from: service)
    }

    nonisolated private static func readClamshellProperty(from service: io_registry_entry_t) -> Bool {
        guard let unmanaged = IORegistryEntryCreateCFProperty(
            service,
            "AppleClamshellState" as CFString,
            kCFAllocatorDefault,
            0
        ) else {
            return false
        }
        let value = unmanaged.takeRetainedValue()
        if let boolValue = value as? Bool {
            return boolValue
        }
        if let number = value as? NSNumber {
            return number.boolValue
        }
        return false
    }

    private func registerInterestNotification() {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard service != IO_OBJECT_NULL else { return }

        guard let port = IONotificationPortCreate(kIOMainPortDefault) else {
            IOObjectRelease(service)
            return
        }

        // Dispatching directly onto the main queue keeps callback isolation trivial and safe.
        IONotificationPortSetDispatchQueue(port, DispatchQueue.main)

        var notification: io_object_t = IO_OBJECT_NULL
        let refcon = Unmanaged.passUnretained(self).toOpaque()

        let result = IOServiceAddInterestNotification(
            port,
            service,
            kIOGeneralInterest,
            { refcon, service, _, _ in
                guard let refcon else { return }
                let isClosed = IOKitClamshellObserver.readClamshellProperty(from: service)
                MainActor.assumeIsolated {
                    let observer = Unmanaged<IOKitClamshellObserver>.fromOpaque(refcon).takeUnretainedValue()
                    observer.handleStateUpdate(isClosed: isClosed)
                }
            },
            refcon,
            &notification
        )

        guard result == KERN_SUCCESS else {
            IONotificationPortDestroy(port)
            IOObjectRelease(service)
            return
        }

        self.rootDomainService = service
        self.notificationPort = port
        self.interestNotification = notification
    }

    private func handleStateUpdate(isClosed: Bool) {
        guard lastKnownClosed != isClosed else { return }
        lastKnownClosed = isClosed
        onChange(isClosed)
    }
}
