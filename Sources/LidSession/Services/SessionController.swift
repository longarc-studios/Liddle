import AppKit
import Combine
import Foundation
import SessionCore

@MainActor
final class SessionController: ObservableObject {
    static let shared = SessionController()
    @Published private(set) var lifecycle = SessionLifecycle()
    @Published private(set) var detail = "Keep this Mac awake with the lid closed."
    @Published private(set) var remaining = 0
    @Published private(set) var thermal = "Normal"
    @Published private(set) var powerMode = "After 30s of warmth"
    @Published var minutes = 15

    @Published private(set) var canKeepBrightness = false

    private var lease: URL?
    private var folder: URL?
    private var brightnessGuard: Process?
    private var authorizationProcess: Process?
    private var activity: NSObjectProtocol?
    private var timer: Timer?
    private var thermalObservation: AnyCancellable?
    private var deadline: TimeInterval = 0
    private var transitionStartedAt: TimeInterval = 0
    private var terminationRequested = false
    private let recoveryKey = "brightnessToRestore"
    private let powerRecoveryKey = "powerModesToRestore"
    private let instanceLock: SessionInstanceLock?
    var canControl: Bool { instanceLock != nil }

    var phase: SessionPhase { lifecycle.phase }
    var isActive: Bool { lifecycle.isActive }
    var isBusy: Bool { lifecycle.isBusy }
    var needsRecovery: Bool { lifecycle.needsRecovery }
    var countdown: String { String(format: "%02d:%02d", remaining / 60, remaining % 60) }
    var menuTitle: String { isActive ? countdown : "" }

    private var restorationCanFinish: Bool {
        authorizationProcess == nil
            && SessionPolicy.restorationAllowsCompletion(
                sleepDisabled: PowerStatus.sleepDisabled(),
                guardLockPresent: FileManager.default.fileExists(atPath: GuardProgram.lockPath),
                displayGuardRunning: brightnessGuard?.isRunning == true)
    }

    init() {
        let controlFailure: String?
        do {
            instanceLock = try SessionInstanceLock()
            controlFailure = nil
        } catch {
            instanceLock = nil
            controlFailure = error.localizedDescription
        }
        lifecycle = SessionLifecycle(
            recoveryRequired: PowerStatus.sleepDisabled() == true
                || FileManager.default.fileExists(atPath: GuardProgram.lockPath)
                || UserDefaults.standard.object(forKey: recoveryKey) != nil
                || UserDefaults.standard.object(forKey: powerRecoveryKey) != nil)
        if needsRecovery {
            detail = "A previous session needs attention. Stop other keep-awake tools before restoring."
            refreshRecoveryOptions()
        }
        if let controlFailure { detail = controlFailure }
        updateStatus()
        thermalObservation = NotificationCenter.default.publisher(
            for: ProcessInfo.thermalStateDidChangeNotification
        )
        .merge(with: NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange))
        .receive(on: RunLoop.main)
        .sink { [weak self] _ in
            self?.updateStatus()
        }
    }

    private func updateStatus() {
        let state = SessionPolicy.thermalLabel(ProcessInfo.processInfo.thermalState)
        if state != thermal { thermal = state }
        let mode =
            ProcessInfo.processInfo.isLowPowerModeEnabled
            ? "On"
            : (folder.map {
                FileManager.default.fileExists(atPath: $0.appendingPathComponent("low-power-request").path)
            } == true
                ? "Starting" : "After 30s of warmth")
        if mode != powerMode { powerMode = mode }
    }

    func start() {
        guard canControl, phase == .idle, SessionPolicy.durations.contains(minutes) else { return }
        guard SessionPolicy.thermalAllowsSession(ProcessInfo.processInfo.thermalState) else {
            detail = "Let the Mac cool before starting again."
            return
        }
        guard PowerStatus.sleepDisabled() == false else {
            detail = "Cannot start: sleep is already disabled or its state is unreadable."
            if PowerStatus.sleepDisabled() == true { lifecycle.requireRecovery() }
            return
        }
        guard !FileManager.default.fileExists(atPath: GuardProgram.lockPath) else {
            lifecycle.requireRecovery()
            detail = "An existing session or unfinished cleanup needs attention."
            return
        }
        do {
            let modes = try PowerModeSnapshot.read()
            let brightness = try DisplayBrightness().read()
            UserDefaults.standard.set(try modes.encoded(), forKey: powerRecoveryKey)
            UserDefaults.standard.set(brightness, forKey: recoveryKey)
            let sessionFolder = URL(fileURLWithPath: "/private/tmp/lids.\(UUID().uuidString)")
            try FileManager.default.createDirectory(
                at: sessionFolder, withIntermediateDirectories: false,
                attributes: [.posixPermissions: 0o700])
            folder = sessionFolder
            let token = sessionFolder.appendingPathComponent("lease")
            guard
                FileManager.default.createFile(
                    atPath: token.path, contents: Data(),
                    attributes: [.posixPermissions: 0o600])
            else {
                throw SessionError("Could not create a session heartbeat.")
            }
            lease = token
            guard let operation = lifecycle.start() else {
                throw SessionError("A session is already in progress.")
            }
            activity = ProcessInfo.processInfo.beginActivity(
                options: .userInitiatedAllowingIdleSystemSleep,
                reason: "Maintain Liddle heartbeat")
            startMonitoring()
            UserDefaults.standard.removeObject(forKey: "lastPowerGuardFailure")
            detail = "Approve the macOS prompt, then wait for On."
            transitionStartedAt = ProcessInfo.processInfo.systemUptime
            let seconds = minutes * 60
            let source = GuardProgram.appleScript(
                pid: getpid(), lease: token.path, seconds: seconds, uid: getuid(), modes: modes)
            Task {
                let result: Result<(Int32, String), Error>
                do { result = .success(try await authorize(source, operation: operation)) } catch {
                    result = .failure(error)
                }
                guard phase == .authorizing(operation) else { return }
                switch result {
                case .success(let (status, _)) where status == 0:
                    lifecycle.authorizationSucceeded(for: operation)
                    transitionStartedAt = ProcessInfo.processInfo.systemUptime
                    deadline = transitionStartedAt + Double(seconds)
                    do { try startBrightnessGuard(seconds: seconds) } catch {
                        end(reason: error.localizedDescription)
                    }
                case .success(let (_, output)):
                    UserDefaults.standard.set(String(output.prefix(2000)), forKey: "lastPowerGuardFailure")
                    end(
                        reason: output.contains("-128")
                            ? "Activation cancelled."
                            : "Sleep guard could not start. Normal sleep is being restored.")
                case .failure(let error):
                    end(reason: error.localizedDescription)
                }
            }
        } catch {
            detail = error.localizedDescription
            if let lease { try? FileManager.default.removeItem(at: lease) }
            lease = nil
            stopMonitoring()
            removeSessionFiles()
            UserDefaults.standard.removeObject(forKey: recoveryKey)
            UserDefaults.standard.removeObject(forKey: powerRecoveryKey)
        }
    }

    func end(reason: String = "Session ended.") {
        guard lifecycle.end() else { return }
        if let lease { try? FileManager.default.removeItem(at: lease) }
        if authorizationProcess?.isRunning == true { authorizationProcess?.terminate() }
        detail = reason
        transitionStartedAt = ProcessInfo.processInfo.systemUptime
    }

    private func tick() {
        updateStatus()
        let uptime = ProcessInfo.processInfo.systemUptime
        if lifecycle.isMonitoringSession {
            monitorSession(at: uptime)
        } else if case .ending(let operation) = phase {
            monitorRestoration(at: uptime, operation: operation)
        }
    }

    private func monitorSession(at uptime: TimeInterval) {
        guard let lease, SessionFiles.renew(lease) else {
            end(reason: read("reason") ?? read("display-error") ?? "Session guard ended the session.")
            return
        }
        guard SessionPolicy.thermalAllowsSession(ProcessInfo.processInfo.thermalState) else {
            end(reason: "Mac became too warm. Let it cool before restarting.")
            return
        }
        guard lifecycle.hasAuthorization else { return }
        remaining = max(0, Int(ceil(deadline - uptime)))
        guard remaining > 0 else {
            end(reason: "Timer finished.")
            return
        }
        if let error = read("display-error") {
            end(reason: error)
            return
        }
        switch phase {
        case .verifying(let operation):
            if PowerStatus.sleepDisabled() == true, read("display-ready") == "ready",
                brightnessGuard?.isRunning == true
            {
                lifecycle.activate(for: operation)
                detail = "You can close the lid now."
            } else if uptime - transitionStartedAt > 10 {
                end(reason: "Could not verify activation. Sleep is being restored.")
            }
        case .active:
            if PowerStatus.sleepDisabled() != true || brightnessGuard?.isRunning != true {
                // The root deadline precedes the UI acknowledgement by up to two seconds.
                end(
                    reason: remaining <= 2
                        ? "Timer finished." : "Session protection changed. Sleep is being restored.")
            }
        default:
            break
        }
    }

    private func monitorRestoration(at uptime: TimeInterval, operation: UUID) {
        if restorationCanFinish {
            let restored = brightnessGuard == nil || read("display-restored") == "restored"
            lifecycle.finishEnding(for: operation, restored: restored)
            stopMonitoring()
            if restored {
                clearRecovery()
            } else {
                detail = "Sleep restored. Brightness needs attention."
                refreshRecoveryOptions()
            }
            if terminationRequested { NSApp.reply(toApplicationShouldTerminate: true) }
        } else if uptime - transitionStartedAt > 18 {
            lifecycle.finishEnding(for: operation, restored: false)
            stopMonitoring()
            detail = "Cleanup is still unconfirmed. Check for other power tools before restoring."
            if terminationRequested {
                terminationRequested = false
                NSApp.reply(toApplicationShouldTerminate: false)
            }
        }
    }

    private func startBrightnessGuard(seconds: Int) throws {
        guard let lease, let executable = Bundle.main.executableURL else {
            throw SessionError("Could not locate the brightness guard.")
        }
        let process = Process()
        process.executableURL = executable
        process.arguments = ["--brightness-guard", lease.path, String(seconds), String(getpid())]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        brightnessGuard = process
    }

    private func read(_ name: String) -> String? {
        guard let folder else { return nil }
        return SessionFiles.message(at: folder.appendingPathComponent(name))
    }

    private func removeSessionFiles() {
        guard let folder else { return }
        try? FileManager.default.removeItem(at: folder)
        self.folder = nil
        updateStatus()
    }

    private func stopMonitoring() {
        timer?.invalidate()
        timer = nil
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
    }

    private func startMonitoring() {
        timer?.invalidate()
        let heartbeat = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        heartbeat.tolerance = 0.2
        // Tracking menus must not starve the session's heartbeat.
        RunLoop.main.add(heartbeat, forMode: .common)
        timer = heartbeat
    }

    private func authorize(_ source: String, operation: UUID) async throws -> (Int32, String) {
        guard lifecycle.allowsAuthorization(for: operation, terminationRequested: terminationRequested) else {
            throw CancellationError()
        }
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", source]
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        authorizationProcess = process
        let result = await Task.detached {
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return (process.terminationStatus, String(decoding: data, as: UTF8.self))
        }.value
        if authorizationProcess === process { authorizationProcess = nil }
        return result
    }

    private func snapshot() throws -> RecoverySnapshot {
        try RecoverySnapshot(
            brightness: UserDefaults.standard.object(forKey: recoveryKey),
            modes: UserDefaults.standard.object(forKey: powerRecoveryKey))
    }

    private func canKeepCurrentBrightness() -> Bool {
        guard canControl, phase == .recoveryRequired, restorationCanFinish else { return false }
        do {
            return try snapshot().canKeepBrightness(
                current: DisplayBrightness().read(), currentModes: PowerModeSnapshot.read(),
                resourcesReleased: restorationCanFinish)
        } catch { return false }
    }

    private func refreshRecoveryOptions() {
        canKeepBrightness = canKeepCurrentBrightness()
        if canKeepBrightness {
            detail =
                "Sleep and power modes are restored. Keep this brightness or restore the saved settings."
        }
    }

    private func clearRecovery() {
        UserDefaults.standard.removeObject(forKey: recoveryKey)
        UserDefaults.standard.removeObject(forKey: powerRecoveryKey)
        canKeepBrightness = false
        brightnessGuard = nil
        lease = nil
        remaining = 0
        removeSessionFiles()
    }

    func keepBrightness() {
        guard canKeepBrightness, canKeepCurrentBrightness(), let operation = lifecycle.recover() else {
            canKeepBrightness = false
            detail = "Power or display status changed. Check the settings before restoring."
            return
        }
        clearRecovery()
        lifecycle.finishRecovery(for: operation, restored: true)
        detail = "Current brightness kept. Normal sleep is allowed."
    }

    func recover() {
        guard canControl, phase == .recoveryRequired, authorizationProcess == nil else { return }
        let saved: RecoverySnapshot
        do { saved = try snapshot() } catch {
            detail = "Saved settings are unreadable. See the recovery steps in the README."
            return
        }
        guard let operation = lifecycle.recover() else { return }
        detail = "Approve macOS to restore the saved sleep and power settings."
        let source = GuardProgram.recoveryAppleScript(modes: saved.modes)
        Task {
            let result: Result<(Int32, String), Error>
            do { result = .success(try await authorize(source, operation: operation)) } catch {
                result = .failure(error)
            }
            guard phase == .recovering(operation) else { return }
            var restored = false
            var failure = "Restoration was not confirmed. Try again."
            if case .success(let (status, _)) = result, status == 0, restorationCanFinish {
                do {
                    if let brightness = saved.brightness {
                        try DisplayBrightness().write(brightness)
                    }
                    guard restorationCanFinish else {
                        throw SessionError("Restoration changed. Try again.")
                    }
                    restored = true
                } catch { failure = error.localizedDescription }
            }
            lifecycle.finishRecovery(for: operation, restored: restored)
            detail =
                restored
                ? "Sleep, brightness, and saved power settings restored." : failure
            if restored { clearRecovery() }
            if terminationRequested {
                terminationRequested = false
                NSApp.reply(toApplicationShouldTerminate: restored)
            }
        }
    }

    func shouldTerminate() -> NSApplication.TerminateReply {
        if case .recovering = phase {
            terminationRequested = true
            if authorizationProcess?.isRunning == true { authorizationProcess?.terminate() }
            return .terminateLater
        }
        if lifecycle.isMonitoringSession {
            terminationRequested = true
            end(reason: "Quitting · restoring normal sleep.")
            return .terminateLater
        }
        if case .ending = phase {
            terminationRequested = true
            return .terminateLater
        }
        return .terminateNow
    }
}
