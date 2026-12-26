import CoreFoundation
import Foundation

public struct RecoverySnapshot {
    public let brightness: Float?
    public let modes: PowerModeSnapshot?

    public init(brightness: Any?, modes: Any?) throws {
        if let brightness {
            guard let value = brightness as? NSNumber,
                CFGetTypeID(value) != CFBooleanGetTypeID(),
                (0...1).contains(value.doubleValue)
            else { throw SessionError("Saved brightness is unreadable.") }
            self.brightness = value.floatValue
        } else {
            self.brightness = nil
        }
        if let modes {
            guard let data = modes as? Data else {
                throw SessionError("Saved power settings are unreadable.")
            }
            self.modes = try PowerModeSnapshot.decode(data)
        } else {
            self.modes = nil
        }
    }

    public func canKeepBrightness(
        current: Float, currentModes: PowerModeSnapshot, resourcesReleased: Bool
    ) -> Bool {
        resourcesReleased && brightness != nil && (0...1).contains(current) && modes == currentModes
    }
}
