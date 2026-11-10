import AppKit
import Combine
import Foundation
import SessionCore

@MainActor
final class SessionController: ObservableObject {
    static let shared = SessionController()
    @Published private(set) var lifecycle = SessionLifecycle()
    @Published private(set) var detail = "Normal sleep is allowed."
    @Published private(set) var remaining = 0
    @Published private(set) var thermal = "Normal"
    @Published var minutes = 15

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

    var phase: SessionPhase { lifecycle.phase }
    var isActive: Bool { lifecycle.isActive }
    var isBusy: Bool { lifecycle.isBusy }
    var needsRecovery: Bool { lifecycle.needsRecovery }
    var countdown: String { String(format: "%02d:%02d", remaining / 60, remaining % 60) }
    var menuTitle: String { isActive ? countdown : "" }

    private var restorationCanFinish: Bool {
        SessionPolicy.restorationAllowsCompletion(
            sleepDisabled: PowerStatus.sleepDisabled(),
            guardLockPresent: FileManager.default.fileExists(atPath: GuardProgram.lockPath),
            displayGuardRunning: brightnessGuard?.isRunning == true)
    }

    init() {
        thermal = SessionPolicy.thermalLabel(ProcessInfo.processInfo.thermalState)
        lifecycle = SessionLifecycle(
            recoveryRequired: PowerStatus.sleepDisabled() == true
                || FileManager.default.fileExists(atPath: GuardProgram.lockPath)
                || UserDefaults.standard.object(forKey: recoveryKey) != nil)
        if needsRecovery { detail = "A previous override may need restoring." }
        thermalObservation = NotificationCenter.default.publisher(
            for: ProcessInfo.thermalStateDidChangeNotification
        )
        .receive(on: RunLoop.main)
        .sink { [weak self] _ in
            self?.thermal = SessionPolicy.thermalLabel(ProcessInfo.processInfo.thermalState)
        }
    }

    func start() {
        guard phase == .idle, SessionPolicy.durations.contains(minutes) else { return }
        guard SessionPolicy.thermalAllowsSession(ProcessInfo.processInfo.thermalState) else {
            detail = "Let the Mac cool before starting again."
            return
        }
        guard PowerStatus.sleepDisabled() == false else {
            detail = "Cannot start: sleep is already disabled or its state is unreadable."
            if PowerStatus.sleepDisabled() == true { lifecycle.requireRecovery() }
            return
        }
        do {
            let brightness = try DisplayBrightness().read()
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
                pid: getpid(), lease: token.path, seconds: seconds, uid: getuid())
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
        thermal = SessionPolicy.thermalLabel(ProcessInfo.processInfo.thermalState)
        let uptime = ProcessInfo.processInfo.systemUptime
        if lifecycle.isMonitoringSession {
            monitorSession(at: uptime)
        } else if case .ending(let operation) = phase {
            monitorRestoration(at: uptime, operation: operation)
        }
    }

    private func monitorSession(at uptime: TimeInterval) {
        guard let lease, FileManager.default.fileExists(atPath: lease.path) else {
            end(reason: read("reason") ?? read("display-error") ?? "Session guard ended the session.")
            return
        }
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: lease.path)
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
            if PowerStatus.sleepDisabled() == true, read("display-ready") != nil,
                brightnessGuard?.isRunning == true
            {
                lifecycle.activate(for: operation)
                detail = "Lid-close override verified · display at 12%"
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
            let restored = brightnessGuard == nil || read("display-restored") != nil
            if restored {
                UserDefaults.standard.removeObject(forKey: recoveryKey)
            } else {
                detail = "Sleep restored. Brightness needs attention."
            }
            lifecycle.finishEnding(for: operation, restored: restored)
            remaining = 0
            brightnessGuard = nil
            lease = nil
            stopMonitoring()
            if restored { removeSessionFiles() }
            if terminationRequested { NSApp.reply(toApplicationShouldTerminate: true) }
        } else if uptime - transitionStartedAt > 18 {
            lifecycle.finishEnding(for: operation, restored: false)
            stopMonitoring()
            detail = "Restoration was not confirmed. Use Restore normal sleep."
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
        return try? String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8)
    }

    private func removeSessionFiles() {
        guard let folder else { return }
        try? FileManager.default.removeItem(at: folder)
        self.folder = nil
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

    func recover() {
        guard let operation = lifecycle.recover() else { return }
        detail = "Approve macOS to restore normal sleep."
        let source = GuardProgram.recoveryAppleScript()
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
                    if let saved = UserDefaults.standard.object(forKey: recoveryKey) as? NSNumber {
                        try DisplayBrightness().write(saved.floatValue)
                    }
                    guard restorationCanFinish else {
                        throw SessionError("Restoration changed. Try again.")
                    }
                    UserDefaults.standard.removeObject(forKey: recoveryKey)
                    brightnessGuard = nil
                    lease = nil
                    remaining = 0
                    restored = true
                } catch { failure = error.localizedDescription }
            }
            lifecycle.finishRecovery(for: operation, restored: restored)
            detail =
                restored
                ? "Normal sleep and brightness restored." : failure
            if restored { removeSessionFiles() }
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
