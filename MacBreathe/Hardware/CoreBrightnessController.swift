import Foundation
import ObjectiveC

/// Dynamically loads Apple's private `CoreBrightness.framework` and talks to
/// `KeyboardBrightnessClient` over runtime messaging (`responds(to:)` + cached IMPs).
///
/// Compatibility & Security Notes:
/// - Does NOT disable SIP, load kernel extensions, or require root privileges.
/// - Does NOT statically link private symbols (fails gracefully if Apple changes them).
/// - Requires App Sandbox to be disabled (`com.apple.security.app-sandbox = false`)
///   because macOS blocks Mach IPC to `corebrightnessd` inside sandboxed apps.
final class CoreBrightnessController: KeyboardBacklightControlling, @unchecked Sendable {
    private static let frameworkPath = "/System/Library/PrivateFrameworks/CoreBrightness.framework"
    private static let clientClassName = "KeyboardBrightnessClient"

    // Exact Objective-C type encodings verified on macOS 27.3.1 (arm64, Mac17,3):
    //   backlightLevelForKeyboard:                   [f24@0:8Q16]
    //   brightnessForKeyboard:                       [f24@0:8Q16]
    //   copyKeyboardBacklightIDs                     [@16@0:8]
    //   enableAutoBrightness:forKeyboard:            [B28@0:8B16Q20]
    //   idleDimTimeForKeyboard:                      [d24@0:8Q16]
    //   isAmbientFeatureAvailableOnKeyboard:         [B24@0:8Q16]
    //   isAutoBrightnessEnabledForKeyboard:          [B24@0:8Q16]
    //   isIdleDimmingSuspendedOnKeyboard:            [B24@0:8Q16]
    //   isKeyboardBuiltIn:                           [B24@0:8Q16]
    //   setBrightness:fadeSpeed:commit:forKeyboard:  [B36@0:8f16i20B24Q28]
    //   setBrightness:forKeyboard:                   [B28@0:8f16Q20]
    //   suspendIdleDimming:forKeyboard:              [B28@0:8B16Q20]
    private typealias GetFloatFn = @convention(c) (AnyObject, Selector, UInt64) -> Float
    private typealias GetBoolFn = @convention(c) (AnyObject, Selector, UInt64) -> Bool
    private typealias GetDoubleFn = @convention(c) (AnyObject, Selector, UInt64) -> Double
    private typealias SetBoolFn = @convention(c) (AnyObject, Selector, Bool, UInt64) -> Bool
    private typealias SetBrightnessFn = @convention(c) (AnyObject, Selector, Float, UInt64) -> Bool
    private typealias SetBrightnessFadeFn = @convention(c) (AnyObject, Selector, Float, Int32, Bool, UInt64) -> Bool

    private struct BoundMethods {
        let copyIDsSelector: Selector?
        let getBrightness: (Selector, GetFloatFn)?
        let setBrightness: (Selector, SetBrightnessFn)?
        let setBrightnessFade: (Selector, SetBrightnessFadeFn)?
        let isBuiltIn: (Selector, GetBoolFn)?
        let isAmbientAvailable: (Selector, GetBoolFn)?
        let isAutoBrightnessEnabled: (Selector, GetBoolFn)?
        let enableAutoBrightness: (Selector, SetBoolFn)?
        let idleDimTime: (Selector, GetDoubleFn)?
        let isIdleDimmingSuspended: (Selector, GetBoolFn)?
        let suspendIdleDimming: (Selector, SetBoolFn)?
    }

    private let lock = NSLock()
    private var client: AnyObject?
    private var methods: BoundMethods?
    private var cachedDeviceInfo: BacklightDeviceInfo?
    private var cachedError: String?

    init() {
        loadFrameworkAndConnect()
    }

    var isAvailable: Bool {
        lock.withLock {
            client != nil && cachedDeviceInfo != nil && (methods?.setBrightnessFade != nil || methods?.setBrightness != nil)
        }
    }

    var deviceInfo: BacklightDeviceInfo? {
        lock.withLock { cachedDeviceInfo }
    }

    var availabilityError: String? {
        lock.withLock { cachedError }
    }

    @discardableResult
    func refreshDevice() -> Bool {
        lock.withLock {
            if client == nil {
                loadFrameworkLocked()
            }
            guard let client, let methods else {
                return false
            }
            guard let idsSel = methods.copyIDsSelector else {
                cachedDeviceInfo = nil
                cachedError = "KeyboardBrightnessClient no longer responds to copyKeyboardBacklightIDs."
                return false
            }

            // Selector starts with `copy`, so Cocoa ownership returns a +1 retained object.
            guard let ids = client.perform(idsSel)?.takeRetainedValue() as? [NSNumber], !ids.isEmpty else {
                cachedDeviceInfo = nil
                cachedError = "No controllable keyboard backlight found. Verify App Sandbox is disabled and this Mac has a built-in backlit keyboard."
                return false
            }

            // Prefer the internal MacBook keyboard when external Apple keyboards are also attached.
            var selectedID = ids[0].uint64Value
            var selectedBuiltIn = false
            for candidate in ids {
                let id = candidate.uint64Value
                let builtIn = methods.isBuiltIn.map { $0.1(client, $0.0, id) } ?? false
                if builtIn {
                    selectedID = id
                    selectedBuiltIn = true
                    break
                }
            }

            let ambientAvailable = methods.isAmbientAvailable.map { $0.1(client, $0.0, selectedID) } ?? false
            let idleTime = methods.idleDimTime.map { $0.1(client, $0.0, selectedID) }

            cachedDeviceInfo = BacklightDeviceInfo(
                id: selectedID,
                isBuiltIn: selectedBuiltIn,
                ambientSensorAvailable: ambientAvailable,
                idleDimTimeSeconds: idleTime
            )

            if methods.setBrightnessFade == nil && methods.setBrightness == nil {
                cachedError = "KeyboardBrightnessClient does not expose a compatible brightness setter."
                return false
            }

            cachedError = nil
            return true
        }
    }

    func readSnapshot() -> BacklightSnapshot? {
        lock.withLock {
            guard let client, let methods, let id = cachedDeviceInfo?.id else { return nil }
            guard let getter = methods.getBrightness else { return nil }

            let rawBrightness = getter.1(client, getter.0, id)
            guard rawBrightness.isFinite, rawBrightness >= 0.0 else { return nil }

            let autoEnabled = methods.isAutoBrightnessEnabled.map { $0.1(client, $0.0, id) }
            let idleSuspended = methods.isIdleDimmingSuspended.map { $0.1(client, $0.0, id) }

            return BacklightSnapshot(
                brightness: max(0.0, min(1.0, rawBrightness)),
                autoBrightnessEnabled: autoEnabled,
                idleDimmingSuspended: idleSuspended
            )
        }
    }

    func readBrightness() -> Float? {
        lock.withLock {
            guard let client, let methods, let id = cachedDeviceInfo?.id else { return nil }
            guard let getter = methods.getBrightness else { return nil }
            let value = getter.1(client, getter.0, id)
            guard value.isFinite, value >= 0.0 else { return nil }
            return max(0.0, min(1.0, value))
        }
    }

    @discardableResult
    func setBrightness(_ level: Float, commit: Bool) -> Bool {
        guard level.isFinite else { return false }
        let clamped = max(0.0, min(1.0, level))

        return lock.withLock {
            guard let client, let methods, let id = cachedDeviceInfo?.id else { return false }

            // Prefer `setBrightness:fadeSpeed:commit:forKeyboard:` so animation ticks can
            // pass `commit: false` and avoid persisting preference writes 30 times per second.
            if let fadeSetter = methods.setBrightnessFade {
                return fadeSetter.1(client, fadeSetter.0, clamped, 0, commit, id)
            }
            if let basicSetter = methods.setBrightness {
                return basicSetter.1(client, basicSetter.0, clamped, id)
            }
            return false
        }
    }

    @discardableResult
    func setAutoBrightness(enabled: Bool) -> Bool {
        lock.withLock {
            guard let client, let methods, let id = cachedDeviceInfo?.id,
                  let setter = methods.enableAutoBrightness else {
                return false
            }
            return setter.1(client, setter.0, enabled, id)
        }
    }

    @discardableResult
    func setIdleDimmingSuspended(_ suspended: Bool) -> Bool {
        lock.withLock {
            guard let client, let methods, let id = cachedDeviceInfo?.id,
                  let setter = methods.suspendIdleDimming else {
                return false
            }
            return setter.1(client, setter.0, suspended, id)
        }
    }

    func restore(snapshot: BacklightSnapshot) {
        _ = setBrightness(snapshot.brightness, commit: true)
        if let auto = snapshot.autoBrightnessEnabled {
            _ = setAutoBrightness(enabled: auto)
        }
        if let suspended = snapshot.idleDimmingSuspended {
            _ = setIdleDimmingSuspended(suspended)
        }
    }

    // MARK: - Private setup

    private func loadFrameworkAndConnect() {
        lock.withLock {
            loadFrameworkLocked()
        }
        _ = refreshDevice()
    }

    private func loadFrameworkLocked() {
        guard let bundle = Bundle(path: Self.frameworkPath), bundle.load() else {
            cachedError = "Could not load CoreBrightness.framework on this macOS version."
            return
        }

        guard let clientClass = NSClassFromString(Self.clientClassName) as? NSObject.Type else {
            cachedError = "KeyboardBrightnessClient class is missing from CoreBrightness.framework."
            return
        }

        let instance = clientClass.init()
        self.client = instance
        self.methods = bindMethods(for: instance)
    }

    private func bindMethods(for instance: AnyObject) -> BoundMethods {
        func bind<Fn>(_ name: String, as type: Fn.Type) -> (Selector, Fn)? {
            let selector = NSSelectorFromString(name)
            guard instance.responds(to: selector) else { return nil }
            let imp = instance.method(for: selector)
            return (selector, unsafeBitCast(imp, to: type))
        }

        let copyIDs = NSSelectorFromString("copyKeyboardBacklightIDs")

        return BoundMethods(
            copyIDsSelector: instance.responds(to: copyIDs) ? copyIDs : nil,
            getBrightness: bind("brightnessForKeyboard:", as: GetFloatFn.self),
            setBrightness: bind("setBrightness:forKeyboard:", as: SetBrightnessFn.self),
            setBrightnessFade: bind("setBrightness:fadeSpeed:commit:forKeyboard:", as: SetBrightnessFadeFn.self),
            isBuiltIn: bind("isKeyboardBuiltIn:", as: GetBoolFn.self),
            isAmbientAvailable: bind("isAmbientFeatureAvailableOnKeyboard:", as: GetBoolFn.self),
            isAutoBrightnessEnabled: bind("isAutoBrightnessEnabledForKeyboard:", as: GetBoolFn.self),
            enableAutoBrightness: bind("enableAutoBrightness:forKeyboard:", as: SetBoolFn.self),
            idleDimTime: bind("idleDimTimeForKeyboard:", as: GetDoubleFn.self),
            isIdleDimmingSuspended: bind("isIdleDimmingSuspendedOnKeyboard:", as: GetBoolFn.self),
            suspendIdleDimming: bind("suspendIdleDimming:forKeyboard:", as: SetBoolFn.self)
        )
    }
}
