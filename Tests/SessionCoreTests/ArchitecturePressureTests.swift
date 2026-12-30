import Darwin
import Foundation
import Testing

@testable import SessionCore

@Suite(.serialized)
struct ArchitecturePressureTests {
    @Test func acquisitionRechecksPowerAfterTakingOwnership() throws {
        let f = try GuardFixture(blockPowerRead: true)
        let p = try f.start()
        defer {
            try? f.releasePowerRead()
            try? FileManager.default.removeItem(at: f.lease)
            p.waitUntilExit()
        }
        try f.waitForPowerRead()
        try "Yes".write(to: f.state, atomically: true, encoding: .utf8)
        try f.releasePowerRead()
        p.waitUntilExit()
        #expect(p.terminationStatus == 24)
        #expect(f.text(f.state) == "Yes")
        #expect(f.text(f.events).isEmpty)
        #expect(!FileManager.default.fileExists(atPath: f.lock.path))
    }

    @Test(arguments: ["-95", "+95", "0.95", "1e95", "NaN95", "prefix95", "95x95", "", "95 "])
    func powerParserRejectsMalformedWholeTokens(_ token: String) throws {
        let f = try GuardFixture(
            powerText:
                "Now drawing from 'Battery Power'\n -InternalBattery-0 (id=1) \(token)%; discharging;\n")
        let p = try f.start()
        p.waitUntilExit()
        #expect(p.terminationStatus != 0)
        #expect(f.text(f.events).isEmpty)
        #expect(f.text(f.state) == "No")
    }

    @Test func validNativeShapedPowerOutputStillWorks() throws {
        let f = try GuardFixture(
            powerText:
                "Now drawing from 'Battery Power'\n -InternalBattery-0 (id=1)\t95%; discharging; 1:00 remaining present: true\n"
        )
        let p = try f.start()
        p.waitUntilExit()
        #expect(p.terminationStatus == 0)
        #expect(f.text(f.events) == "enable\nrestore\n")
    }

    @Test func recoveryCannotFinishWhileAnOldDisplayWorkerIsStopped() throws {
        let worker = Process()
        worker.executableURL = URL(fileURLWithPath: "/bin/sleep")
        worker.arguments = ["30"]
        try worker.run()
        defer {
            _ = kill(worker.processIdentifier, SIGCONT)
            if worker.isRunning { worker.terminate() }
            worker.waitUntilExit()
        }
        #expect(kill(worker.processIdentifier, SIGSTOP) == 0)
        var lifecycle = SessionLifecycle(recoveryRequired: true)
        let pending = lifecycle.recover()
        let operation = try #require(pending)
        let complete = SessionPolicy.restorationAllowsCompletion(
            sleepDisabled: false, guardLockPresent: false, displayGuardRunning: worker.isRunning)
        #expect(!complete)
        let accepted = lifecycle.finishRecovery(for: operation, restored: complete)
        #expect(accepted)
        #expect(lifecycle.needsRecovery)
        let restart = lifecycle.start()
        #expect(restart == nil)
    }
    @Test func cancellationDuringPowerReadCannotAcquireAnOverride() throws {
        let f = try GuardFixture(blockPowerRead: true)
        let p = try f.start()
        defer {
            try? f.releasePowerRead()
            try? FileManager.default.removeItem(at: f.lease)
            p.waitUntilExit()
        }
        try f.waitForPowerRead()
        try FileManager.default.removeItem(at: f.lease)
        try f.releasePowerRead()
        p.waitUntilExit()
        #expect(p.terminationStatus == 23)
        #expect(f.text(f.events).isEmpty)
        #expect(f.text(f.state) == "No")
    }

    @Test func parentExitDuringPowerReadCannotAcquireAnOverride() throws {
        let f = try GuardFixture(blockPowerRead: true)
        let parent = Process()
        parent.executableURL = URL(fileURLWithPath: "/bin/sleep")
        parent.arguments = ["30"]
        try parent.run()
        let p = try f.start(pid: parent.processIdentifier)
        defer {
            try? f.releasePowerRead()
            try? FileManager.default.removeItem(at: f.lease)
            if parent.isRunning { parent.terminate() }
            parent.waitUntilExit()
            p.waitUntilExit()
        }
        try f.waitForPowerRead()
        parent.terminate()
        parent.waitUntilExit()
        try f.releasePowerRead()
        p.waitUntilExit()
        #expect(p.terminationStatus == 22)
        #expect(f.text(f.events).isEmpty)
        #expect(f.text(f.state) == "No")
    }

    @Test func competingGuardsHaveOnlyOneWriter() throws {
        for _ in 0..<8 {
            let f = try GuardFixture(blockPowerRead: true)
            let first = try f.start(seconds: 30)
            let second = try f.start(seconds: 30)
            defer {
                try? f.releasePowerRead()
                try? FileManager.default.removeItem(at: f.lease)
                first.waitUntilExit()
                second.waitUntilExit()
            }
            try f.waitForPowerRead()
            try f.releasePowerRead()
            try f.waitForEnable()
            let deadline = ProcessInfo.processInfo.systemUptime + 5
            while first.isRunning && second.isRunning && ProcessInfo.processInfo.systemUptime < deadline {
                Thread.sleep(forTimeInterval: 0.02)
            }
            #expect(first.isRunning != second.isRunning)
            try FileManager.default.removeItem(at: f.lease)
            first.waitUntilExit()
            second.waitUntilExit()
            #expect([first.terminationStatus, second.terminationStatus].filter { $0 == 0 }.count == 1)
            #expect(f.text(f.events) == "enable\nrestore\n")
            #expect(!FileManager.default.fileExists(atPath: f.lock.path))
        }
    }

    private func probeBuildInspection(
        mode: String, inspectionCommand: String, guardPresent: Bool = false
    ) throws -> (Int32, String) {
        let project = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let script = try String(
            contentsOf: project.appendingPathComponent("script/build_and_run.sh"), encoding: .utf8)
        let boundary = try #require(script.range(of: "\nswift build "))
        let f = try GuardFixture()
        if guardPresent {
            try FileManager.default.createDirectory(at: f.lock, withIntermediateDirectories: false)
        }
        let original = String(script[..<boundary.lowerBound])
        try #require(original.contains(GuardProgram.lockPath))
        let prefix =
            original
            .replacingOccurrences(of: GuardProgram.lockPath, with: ProcessIO.shellQuote(f.lock.path))
            .replacingOccurrences(of: "/bin/ps -axo comm=", with: inspectionCommand)
        let probe = f.folder.appendingPathComponent("build.sh")
        try (prefix + "\nprintf '%s\\n' BUILD_REACHED\n").write(to: probe, atomically: true, encoding: .utf8)
        return try ProcessIO.run("/bin/bash", [probe.path, mode])
    }

    @Test func buildInspectionFailureCannotBeTreatedAsNoApp() throws {
        let (status, output) = try probeBuildInspection(mode: "--verify", inspectionCommand: "/bin/false")
        #expect(status != 0)
        #expect(!output.contains("BUILD_REACHED"))
    }

    @Test func installationRefusesAnOpenCopyAtAnotherPath() throws {
        let (status, output) = try probeBuildInspection(
            mode: "--verify",
            inspectionCommand: "/usr/bin/printf '/archive/Lids.app/Contents/MacOS/LidSession'")
        #expect(status != 0)
        #expect(!output.contains("BUILD_REACHED"))
    }

    @Test func installationRefusesAnActiveGuardEvenWithoutAnApp() throws {
        let (status, output) = try probeBuildInspection(
            mode: "--verify", inspectionCommand: "/usr/bin/printf ''", guardPresent: true)
        #expect(status != 0)
        #expect(!output.contains("BUILD_REACHED"))
    }

    @Test func packagingDoesNotRequireProcessInspection() throws {
        let (status, output) = try probeBuildInspection(mode: "--build-only", inspectionCommand: "/bin/false")
        #expect(status == 0)
        #expect(output.contains("BUILD_REACHED"))
    }

    @Test func knownAbsentAppCanReachTheBuildStep() throws {
        let (status, output) = try probeBuildInspection(
            mode: "--verify", inspectionCommand: "/usr/bin/printf ''")
        #expect(status == 0)
        #expect(output.contains("BUILD_REACHED"))
    }

    @Test func cleanupCannotBeInterruptedByAnotherTerminationRequest() throws {
        let f = try GuardFixture(closed: true)
        let p = try f.start(seconds: 30)
        defer {
            try? FileManager.default.removeItem(at: f.lease)
            p.waitUntilExit()
        }
        try f.waitForEnable()
        try FileManager.default.removeItem(at: f.lease)
        let deadline = ProcessInfo.processInfo.systemUptime + 5
        while !f.text(f.events).contains("restore") && ProcessInfo.processInfo.systemUptime < deadline {
            Thread.sleep(forTimeInterval: 0.01)
        }
        #expect(f.text(f.events).contains("restore"))
        #expect(kill(p.processIdentifier, SIGTERM) == 0)
        p.waitUntilExit()
        let status = p.terminationStatus
        let power = f.text(f.state)
        let lockRemains = FileManager.default.fileExists(atPath: f.lock.path)
        #expect(status == 0)
        #expect(power == "No")
        #expect(!lockRemains)
    }

    @Test func globalPowerLockUsesARootOwnedNamespace() throws {
        let parent = URL(fileURLWithPath: GuardProgram.lockPath).deletingLastPathComponent()
            .resolvingSymlinksInPath()
        let attributes = try FileManager.default.attributesOfItem(atPath: parent.path)
        let owner = try #require(attributes[.ownerAccountID] as? NSNumber)
        let mode = try #require(attributes[.posixPermissions] as? NSNumber)
        #expect(owner.uint32Value == 0)
        #expect(mode.intValue & 0o022 == 0)
    }

}
