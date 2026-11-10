import Darwin
import Foundation

protocol BrightnessDevice {
    func read() throws -> Float
    func write(_ value: Float) throws
}
extension DisplayBrightness: BrightnessDevice {}

public enum BrightnessGuard {
    /// Runs as the signed-in user, separate from both the UI and root guard.
    public static func run(lease: URL, seconds: Int, appPID: Int32) -> Int32 {
        guard (1...3600).contains(seconds), appPID > 1 else { return 2 }
        signal(SIGTERM, SIG_IGN)
        signal(SIGINT, SIG_IGN)
        let activity = ProcessInfo.processInfo.beginActivity(
            options: .userInitiatedAllowingIdleSystemSleep,
            reason: "Monitor Liddle thermal state")
        defer { ProcessInfo.processInfo.endActivity(activity) }
        return run(
            lease: lease, seconds: seconds, appPID: appPID,
            makeDisplay: { try DisplayBrightness() },
            thermal: { ProcessInfo.processInfo.thermalState })
    }

    static func run(
        lease: URL, seconds: Int, appPID: Int32,
        makeDisplay: () throws -> BrightnessDevice,
        thermal: () -> ProcessInfo.ThermalState
    ) -> Int32 {
        let folder = lease.deletingLastPathComponent()
        let reason = folder.appendingPathComponent("reason")
        func report(_ text: String, to name: String) {
            try? text.write(to: folder.appendingPathComponent(name), atomically: true, encoding: .utf8)
        }
        var original: Float?
        var display: BrightnessDevice?
        defer {
            if let original, let display {
                do {
                    try display.write(original)
                    report("restored", to: "display-restored")
                } catch { report(error.localizedDescription, to: "display-error") }
            }
        }
        do {
            guard SessionPolicy.leaseIsFresh(at: lease), kill(appPID, 0) == 0 else { return 3 }
            let controller = try makeDisplay()
            display = controller
            let baseline = try controller.read()
            original = baseline
            report(String(baseline), to: "original-brightness")
            guard SessionPolicy.thermalAllowsSession(thermal()) else {
                throw SessionError("Mac is too warm to start a session.")
            }
            try controller.write(SessionPolicy.brightness)
            report("ready", to: "display-ready")
            let deadline = ProcessInfo.processInfo.systemUptime + Double(seconds)
            while SessionPolicy.leaseIsFresh(at: lease), kill(appPID, 0) == 0 {
                if !SessionPolicy.thermalAllowsSession(thermal()) {
                    try? "Mac became too warm".write(to: reason, atomically: true, encoding: .utf8)
                    break
                }
                if ProcessInfo.processInfo.systemUptime >= deadline {
                    try? "Timer finished".write(to: reason, atomically: true, encoding: .utf8)
                    break
                }
                // Keep auto brightness from silently undoing session dimming.
                if PowerStatus.lidClosed() != true,
                    abs(try controller.read() - SessionPolicy.brightness) > 0.025
                {
                    try controller.write(SessionPolicy.brightness)
                }
                Thread.sleep(forTimeInterval: 1)
            }
            try? FileManager.default.removeItem(at: lease)
            return 0
        } catch {
            report(error.localizedDescription, to: "display-error")
            try? FileManager.default.removeItem(at: lease)
            return 1
        }
    }
}
