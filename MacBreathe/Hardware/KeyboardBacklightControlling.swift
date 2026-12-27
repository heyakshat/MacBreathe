import Foundation

/// Metadata describing the detected keyboard backlight hardware.
struct BacklightDeviceInfo: Sendable, Equatable {
    let id: UInt64
    let isBuiltIn: Bool
    let ambientSensorAvailable: Bool
    let idleDimTimeSeconds: Double?

    var hexID: String {
        "0x" + String(id, radix: 16)
    }
}

/// Captured state restored when breathing stops or the app exits.
struct BacklightSnapshot: Sendable, Equatable {
    let brightness: Float
    let autoBrightnessEnabled: Bool?
    let idleDimmingSuspended: Bool?
}

/// Hardware abstraction for reading and writing keyboard backlight brightness.
///
/// Keeping this behind a protocol cleanly decouples the breathing engine from
/// private CoreBrightness internals and makes it straightforward to swap
/// implementations or plug in mocks for testing.
protocol KeyboardBacklightControlling: AnyObject, Sendable {
    var isAvailable: Bool { get }
    var deviceInfo: BacklightDeviceInfo? { get }
    var availabilityError: String? { get }

    @discardableResult
    func refreshDevice() -> Bool

    func readSnapshot() -> BacklightSnapshot?
    func readBrightness() -> Float?

    @discardableResult
    func setBrightness(_ level: Float, commit: Bool) -> Bool

    @discardableResult
    func setAutoBrightness(enabled: Bool) -> Bool

    @discardableResult
    func setIdleDimmingSuspended(_ suspended: Bool) -> Bool

    func restore(snapshot: BacklightSnapshot)
}
