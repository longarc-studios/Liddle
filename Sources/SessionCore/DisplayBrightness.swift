import CoreGraphics
import Darwin
import Foundation

/// Local utility only. DisplayServices is an Apple private API; unavailable or
/// non-working implementations fail activation instead of pretending to dim.
public final class DisplayBrightness {
    private typealias Get = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias Set = @convention(c) (CGDirectDisplayID, Float) -> Int32
    private let framework: UnsafeMutableRawPointer
    private let getValue: Get
    private let setValue: Set
    public let displayID: CGDirectDisplayID

    public init() throws {
        guard
            let handle = dlopen(
                "/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY)
        else {
            throw SessionError("This macOS version does not expose built-in brightness control.")
        }
        var initialized = false
        defer { if !initialized { dlclose(handle) } }
        guard let getSymbol = dlsym(handle, "DisplayServicesGetBrightness"),
            let setSymbol = dlsym(handle, "DisplayServicesSetBrightness")
        else {
            throw SessionError("This macOS version does not expose built-in brightness control.")
        }
        framework = handle
        getValue = unsafeBitCast(getSymbol, to: Get.self)
        setValue = unsafeBitCast(setSymbol, to: Set.self)
        var displays = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(16, &displays, &count) == .success,
            let builtIn = displays.prefix(Int(count)).first(where: { CGDisplayIsBuiltin($0) != 0 })
        else {
            throw SessionError("No built-in display was found.")
        }
        displayID = builtIn
        initialized = true
    }

    deinit { dlclose(framework) }

    public func read() throws -> Float {
        var value: Float = 0
        guard getValue(displayID, &value) == 0, value.isFinite, (0...1).contains(value) else {
            throw SessionError("Could not read the built-in display brightness.")
        }
        return value
    }

    public func write(_ value: Float) throws {
        guard value.isFinite, (0...1).contains(value), setValue(displayID, value) == 0 else {
            throw SessionError("Could not change the built-in display brightness.")
        }
        Thread.sleep(forTimeInterval: 0.25)
        guard abs(try read() - value) <= 0.025 else {
            throw SessionError("macOS did not confirm the requested brightness.")
        }
    }
}

public struct SessionError: LocalizedError {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}
