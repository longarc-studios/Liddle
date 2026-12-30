import Foundation

public enum SessionPolicy {
    public static let brightness: Float = 0.12
    static let freshAge = -2.0...12.0
    public static let durations = [5, 15, 30, 60]

    public static func restorationAllowsCompletion(
        sleepDisabled: Bool?, guardLockPresent: Bool, displayGuardRunning: Bool
    ) -> Bool {
        sleepDisabled == false && !guardLockPresent && !displayGuardRunning
    }
    public static func thermalAllowsSession(_ state: ProcessInfo.ThermalState) -> Bool {
        switch state {
        case .nominal, .fair: return true
        case .serious, .critical: return false
        @unknown default: return false
        }
    }
    public static func thermalLabel(_ state: ProcessInfo.ThermalState) -> String {
        switch state {
        case .nominal: return "Normal"
        case .fair: return "Warm"
        case .serious: return "Serious · cutoff"
        case .critical: return "Critical · cutoff"
        @unknown default: return "Unknown · cutoff"
        }
    }
    public static func leaseIsFresh(at url: URL, now: Date = Date()) -> Bool {
        SessionFiles.leaseIsFresh(at: url, now: now)
    }
}
