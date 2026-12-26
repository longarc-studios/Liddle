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
        thermal: () -> ProcessInfo.ThermalState,
        uptime: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
        pause: (TimeInterval) -> Void = { Thread.sleep(forTimeInterval: $0) },
        lowPowerEnabled: () -> Bool = { ProcessInfo.processInfo.isLowPowerModeEnabled },
        powerCleanup: () throws -> Void = { try BrightnessGuard.waitForPowerCleanup() }
    ) -> Int32 {
        guard (1...3600).contains(seconds), appPID > 1 else { return 2 }
        let folder = lease.deletingLastPathComponent()
        let reason = folder.appendingPathComponent("reason")
        func report(_ text: String, to name: String) {
            try? text.write(to: folder.appendingPathComponent(name), atomically: true, encoding: .utf8)
        }
        var original: Float?
        var display: BrightnessDevice?
        defer {
            if let original, let display {
                let cleanup = Result { try powerCleanup() }
                do {
                    try display.write(original)
                    try cleanup.get()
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
            let started = uptime()
            guard started.isFinite, started >= 0 else {
                throw SessionError("Thermal monitoring could not read a reliable clock.")
            }
            let deadline = started + Double(seconds)
            var policy = ThermalPowerPolicy()
            var requestedAt: TimeInterval?
            while SessionPolicy.leaseIsFresh(at: lease), kill(appPID, 0) == 0 {
                let now = uptime()
                let pressure = thermal()
                let action = policy.observe(pressure, at: now)
                if action == .endSession {
                    let message =
                        SessionPolicy.thermalAllowsSession(pressure)
                        ? "Thermal monitoring lost reliable timing" : "Mac became too warm"
                    try? message.write(to: reason, atomically: true, encoding: .utf8)
                    break
                }
                if now >= deadline {
                    try? "Timer finished".write(to: reason, atomically: true, encoding: .utf8)
                    break
                }
                switch action {
                case .requestLowPower:
                    let request = folder.appendingPathComponent("low-power-request")
                    let descriptor = open(
                        request.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
                    guard descriptor >= 0 else { throw SessionError("Could not request Low Power Mode.") }
                    guard close(descriptor) == 0 else {
                        throw SessionError("Could not finish requesting Low Power Mode.")
                    }
                    requestedAt = now
                case .none, .endSession:
                    break
                }
                if let requestedAt, now - requestedAt >= 5, !lowPowerEnabled() {
                    throw SessionError("Low Power Mode could not be confirmed. The session is ending.")
                }
                // Keep auto brightness from silently undoing session dimming.
                if PowerStatus.lidClosed() != true,
                    abs(try controller.read() - SessionPolicy.brightness) > 0.025
                {
                    try controller.write(SessionPolicy.brightness)
                }
                pause(1)
            }
            try? FileManager.default.removeItem(at: lease)
            return 0
        } catch {
            report(error.localizedDescription, to: "display-error")
            try? FileManager.default.removeItem(at: lease)
            return 1
        }
    }

    static func waitForPowerCleanup(
        lockPresent: () -> Bool = {
            FileManager.default.fileExists(atPath: GuardProgram.lockPath)
        },
        pause: (TimeInterval) -> Void = { Thread.sleep(forTimeInterval: $0) }
    ) throws {
        for _ in 0..<150 {
            if !lockPresent() {
                // Power-mode changes can animate brightness after pmset returns.
                pause(0.5)
                guard !lockPresent() else {
                    throw SessionError("Power cleanup changed. Use the restore button.")
                }
                return
            }
            pause(0.1)
        }
        throw SessionError("Power cleanup was not confirmed. Use the restore button.")
    }
}
