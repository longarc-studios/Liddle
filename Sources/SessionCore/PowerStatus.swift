import Foundation
import IOKit

public enum PowerStatus {
    public static func sleepDisabled() -> Bool? {
        property("SleepDisabled")
    }
    public static func lidClosed() -> Bool? {
        property("AppleClamshellState")
    }
    private static func property(_ key: String) -> Bool? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        return IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? Bool
    }
}
