import Darwin
import Foundation
import Testing

@testable import SessionCore

// These tests launch multiple system tools. Serializing them avoids resource
// contention turning an activation observation into a flaky two-second race.
@Suite(.serialized) struct GuardTests {
    @Test func timerRestoresOnlyItsSleepOverride() throws {
        let f = try GuardFixture()
        let p = try f.start()
        p.waitUntilExit()
        #expect(p.terminationStatus == 0)
        #expect(f.text(f.state) == "No")
        #expect(f.text(f.events) == "enable\nrestore\n")
        #expect(!FileManager.default.fileExists(atPath: f.lock.path))
    }

    enum MalformedLease: CaseIterable {
        case nonempty, shared, extraLink, readOnly
    }

    @Test(arguments: MalformedLease.allCases)
    func allWorkersRejectMalformedLeases(_ kind: MalformedLease) throws {
        let f = try GuardFixture()
        switch kind {
        case .nonempty:
            try Data([1]).write(to: f.lease)
        case .shared, .readOnly:
            try FileManager.default.setAttributes(
                [.posixPermissions: kind == .shared ? 0o644 : 0o400], ofItemAtPath: f.lease.path)
        case .extraLink:
            try FileManager.default.linkItem(at: f.lease, to: f.folder.appendingPathComponent("copy"))
        }
        #expect(!SessionFiles.renew(f.lease))
        #expect(!SessionPolicy.leaseIsFresh(at: f.lease))
        let p = try f.start()
        p.waitUntilExit()
        #expect(p.terminationStatus == 23)
        #expect(f.text(f.events).isEmpty)
        #expect(!FileManager.default.fileExists(atPath: f.lock.path))
    }

    @Test func malformedLeaseDuringStartupPreventsEnablement() throws {
        let f = try GuardFixture(blockPowerRead: true)
        let p = try f.start()
        defer {
            try? f.releasePowerRead()
            p.waitUntilExit()
        }
        try f.waitForPowerRead()
        try Data([1]).write(to: f.lease)
        try f.releasePowerRead()
        p.waitUntilExit()
        #expect(p.terminationStatus == 23)
        #expect(f.text(f.events).isEmpty)
        #expect(!FileManager.default.fileExists(atPath: f.lock.path))
    }

    @Test func malformedLeaseDuringSessionRestoresEarly() throws {
        let f = try GuardFixture()
        let p = try f.start(seconds: 8)
        try f.waitForEnable()
        let start = ProcessInfo.processInfo.systemUptime
        try Data([1]).write(to: f.lease)
        p.waitUntilExit()
        #expect(ProcessInfo.processInfo.systemUptime - start < 5)
        #expect(f.text(f.state) == "No")
        #expect(f.text(f.events) == "enable\nrestore\n")
        #expect(!FileManager.default.fileExists(atPath: f.lock.path))
    }

    @Test func removedLeaseRestoresEarly() throws {
        let f = try GuardFixture()
        let p = try f.start(seconds: 30)
        try f.waitForEnable()
        try FileManager.default.removeItem(at: f.lease)
        p.waitUntilExit()
        #expect(p.terminationStatus == 0)
        #expect(f.text(f.events) == "enable\nrestore\n")
    }

    @Test func inheritedIgnoredTerminationCannotDelayRestoration() throws {
        let f = try GuardFixture()
        let p = try f.start(seconds: 8, inheritedIgnoredTermination: true)
        try f.waitForEnable()
        try FileManager.default.removeItem(at: f.lease)
        let deadline = ProcessInfo.processInfo.systemUptime + 3
        while p.isRunning && ProcessInfo.processInfo.systemUptime < deadline {
            Thread.sleep(forTimeInterval: 0.02)
        }
        let endedEarly = !p.isRunning
        let earlyPowerState = f.text(f.state)
        let earlyLockRemains = FileManager.default.fileExists(atPath: f.lock.path)
        p.waitUntilExit()
        #expect(endedEarly)
        #expect(earlyPowerState == "No")
        #expect(!earlyLockRemains)
        #expect(p.terminationStatus == 0)
        #expect(f.text(f.events) == "enable\nrestore\n")
    }

    @Test func frozenAppHeartbeatRestoresEarly() throws {
        let f = try GuardFixture()
        let p = try f.start(seconds: 30)
        try f.waitForEnable()
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSinceNow: -20)], ofItemAtPath: f.lease.path)
        p.waitUntilExit()
        #expect(p.terminationStatus == 0)
        #expect(f.text(f.state) == "No")
    }

    @Test func appDeathRestoresEarly() throws {
        let f = try GuardFixture()
        let parent = Process()
        parent.executableURL = URL(fileURLWithPath: "/bin/sleep")
        parent.arguments = ["30"]
        try parent.run()
        defer { if parent.isRunning { parent.terminate() } }
        let p = try f.start(seconds: 30, pid: parent.processIdentifier)
        try f.waitForEnable()
        parent.terminate()
        parent.waitUntilExit()
        p.waitUntilExit()
        #expect(p.terminationStatus == 0)
        #expect(f.text(f.state) == "No")
    }

    @Test func lowBatteryEndsSession() throws {
        let f = try GuardFixture(battery: 11)
        let p = try f.start(seconds: 30)
        try f.waitForEnable()
        try "Now drawing from 'Battery Power'\n -InternalBattery-0 10%; discharging;\n".write(
            to: f.power, atomically: true, encoding: .utf8)
        p.waitUntilExit()
        #expect(p.terminationStatus == 0)
        #expect(f.text(f.events) == "enable\nrestore\n")
    }

    @Test func existingOverrideIsPreserved() throws {
        let f = try GuardFixture(initial: "Yes")
        let p = try f.start()
        p.waitUntilExit()
        #expect(p.terminationStatus == 24)
        #expect(f.text(f.state) == "Yes")
        #expect(f.text(f.events).isEmpty)
    }

    @Test func unreadableFlagCannotActivate() throws {
        let f = try GuardFixture(initial: "Unknown")
        let p = try f.start()
        p.waitUntilExit()
        #expect(p.terminationStatus == 24)
        #expect(f.text(f.events).isEmpty)
    }

    @Test func staleLeaseCannotActivate() throws {
        let f = try GuardFixture()
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSinceNow: -20)], ofItemAtPath: f.lease.path)
        let p = try f.start()
        p.waitUntilExit()
        #expect(p.terminationStatus == 23)
        #expect(f.text(f.events).isEmpty)
    }

    @Test func concurrentGuardCannotAcquireTheSessionLock() throws {
        let f = try GuardFixture()
        try FileManager.default.createDirectory(at: f.lock, withIntermediateDirectories: false)
        let p = try f.start()
        p.waitUntilExit()
        #expect(p.terminationStatus == 25)
        #expect(f.text(f.events).isEmpty)
        #expect(f.text(f.state) == "No")
    }

    @Test func symlinkLeaseCannotActivate() throws {
        let f = try GuardFixture()
        try FileManager.default.removeItem(at: f.lease)
        try FileManager.default.createSymbolicLink(at: f.lease, withDestinationURL: f.state)
        let p = try f.start()
        p.waitUntilExit()
        #expect(p.terminationStatus == 23)
        #expect(f.text(f.events).isEmpty)
    }

    @Test func outOfRangeDurationCannotActivate() throws {
        let f = try GuardFixture()
        let p = try f.start(seconds: 3601)
        p.waitUntilExit()
        #expect(p.terminationStatus == 21)
        #expect(f.text(f.events).isEmpty)
    }

    @Test func failedRestorationRetainsLockAndReportsFailure() throws {
        let f = try GuardFixture(failRestore: true)
        let p = try f.start()
        p.waitUntilExit()
        #expect(p.terminationStatus == 30)
        #expect(f.text(f.state) == "Yes")
        #expect(FileManager.default.fileExists(atPath: f.lock.path))
    }

    @Test func closedLidRequestsSleepAfterRestoration() throws {
        let f = try GuardFixture(closed: true)
        let p = try f.start()
        p.waitUntilExit()
        #expect(f.text(f.events) == "enable\nrestore\nsleep\n")
    }

    @Test func sourceSwitchReappliesWithoutExtendingDeadline() throws {
        let f = try GuardFixture()
        let started = Date()
        let p = try f.start(seconds: 3)
        try f.waitForEnable()
        Thread.sleep(forTimeInterval: 0.3)
        try "Now drawing from 'Battery Power'\n -InternalBattery-0  80%; discharging;\n".write(
            to: f.power, atomically: true, encoding: .utf8)
        p.waitUntilExit()
        #expect(p.terminationStatus == 0)
        #expect(f.text(f.events) == "enable\nenable\nrestore\n")
        #expect(Date().timeIntervalSince(started) < 6)
    }

    @Test func thermalPolicyHasPositiveAndNegativeCases() {
        #expect(SessionPolicy.thermalAllowsSession(.nominal))
        #expect(SessionPolicy.thermalAllowsSession(.fair))
        #expect(!SessionPolicy.thermalAllowsSession(.serious))
        #expect(!SessionPolicy.thermalAllowsSession(.critical))
    }

    @Test func shellValuesRoundTripWithoutExecution() throws {
        let value = "space ' quote \" and $(touch /should-never-exist) `id`\nnext"
        let (status, output) = try ProcessIO.run(
            "/bin/bash", ["-c", "printf '%s' " + ProcessIO.shellQuote(value)])
        #expect(status == 0)
        #expect(output == value)
    }

    @Test func appleScriptValuesRoundTripWithoutExecution() throws {
        let value = "quotes \" ' backslash \\ newline\n$(never-run) `id`"
        let (status, output) = try ProcessIO.run(
            "/usr/bin/osascript", ["-e", "return " + ProcessIO.appleScriptQuote(value)])
        #expect(status == 0)
        #expect(output == value + "\n")
    }

    @Test func guardBootstrapReportsEarlyFailure() throws {
        let f = try GuardFixture()
        let command = GuardProgram.launchCommand(
            pid: getpid(), lease: "/unused", seconds: 30, uid: getuid(),
            modes: f.baselineModes,
            program: "printf 'controlled startup failure\\n' >&2; exit 23")
        let (status, output) = try ProcessIO.run("/bin/sh", ["-c", command])
        #expect(status == 1)
        #expect(output.contains("GUARD_EXIT:23"))
        #expect(output.contains("controlled startup failure"))
    }

    @Test func guardBootstrapReportsRunningChild() throws {
        let f = try GuardFixture()
        let command = GuardProgram.launchCommand(
            pid: getpid(), lease: "/unused", seconds: 30, uid: getuid(),
            modes: f.baselineModes,
            program: "/bin/sleep 2")
        let (status, output) = try ProcessIO.run("/bin/sh", ["-c", command])
        #expect(status == 0)
        #expect(output.contains("GUARD_STARTED"))
    }

    @Test func guardBootstrapWorksThroughAppleScriptWithoutAConsole() throws {
        let f = try GuardFixture()
        let command = GuardProgram.launchCommand(
            pid: getpid(), lease: "/unused", seconds: 30, uid: getuid(),
            modes: f.baselineModes,
            program: "/bin/sleep 2")
        let source = "do shell script " + ProcessIO.appleScriptQuote(command)
        let (status, output) = try ProcessIO.run("/usr/bin/osascript", ["-e", source])
        #expect(status == 0)
        #expect(output.contains("GUARD_STARTED"))
    }

    @Test func reopenedLidCancelsPendingSleepRequest() throws {
        let f = try GuardFixture(closed: true)
        let p = try f.start()
        try f.waitForEnable()
        for _ in 0..<100 {
            if f.text(f.events).contains("restore") { break }
            Thread.sleep(forTimeInterval: 0.05)
        }
        Thread.sleep(forTimeInterval: 0.4)
        let replacement = try String(contentsOf: f.ioreg, encoding: .utf8)
            .replacingOccurrences(of: "AppleClamshellState\" = Yes", with: "AppleClamshellState\" = No")
        try replacement.write(to: f.ioreg, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: f.ioreg.path)
        p.waitUntilExit()
        #expect(p.terminationStatus == 0)
        #expect(f.text(f.events) == "enable\nrestore\n")
    }

    @Test(arguments: [
        "", "Now drawing from 'Unknown Power'\n",
        "Now drawing from 'Battery Power'\n -InternalBattery-0 unknown\n",
        "Now drawing from 'Battery Power'\n -InternalBattery-0 101%; discharging;\n",
    ])
    func unreadablePowerCannotAcquireAnOverride(_ power: String) throws {
        let f = try GuardFixture(powerText: power)
        let p = try f.start()
        p.waitUntilExit()
        #expect(p.terminationStatus != 0)
        #expect(f.text(f.events).isEmpty)
        #expect(f.text(f.state) == "No")
        #expect(!FileManager.default.fileExists(atPath: f.lock.path))
    }

    @Test func lowBatteryCannotAcquireAnOverride() throws {
        let f = try GuardFixture(battery: 9)
        let p = try f.start()
        p.waitUntilExit()
        #expect(p.terminationStatus != 0)
        #expect(f.text(f.events).isEmpty)
    }

    @Test func switchingToLowBatteryRestoresWithoutReapplying() throws {
        let f = try GuardFixture()
        let p = try f.start(seconds: 30)
        try f.waitForEnable()
        try "Now drawing from 'Battery Power'\n -InternalBattery-0 5%; discharging;\n".write(
            to: f.power, atomically: true, encoding: .utf8)
        p.waitUntilExit()
        #expect(p.terminationStatus == 0)
        #expect(f.text(f.events) == "enable\nrestore\n")
    }

    @Test func deadlineSurvivesAFrozenWallClock() throws {
        let f = try GuardFixture()
        let p = try f.start(seconds: 1, frozenClock: true)
        let deadline = ProcessInfo.processInfo.systemUptime + 4
        while p.isRunning && ProcessInfo.processInfo.systemUptime < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        let endedOnTime = !p.isRunning
        // Always release a failing fixture instead of leaving a test guard running.
        if p.isRunning { try FileManager.default.removeItem(at: f.lease) }
        p.waitUntilExit()
        #expect(endedOnTime)
        #expect(f.text(f.state) == "No")
    }

    @Test func terminationRestoresAndReleasesTheLock() throws {
        let f = try GuardFixture()
        let p = try f.start(seconds: 30)
        try f.waitForEnable()
        p.terminate()
        p.waitUntilExit()
        #expect(f.text(f.state) == "No")
        #expect(!FileManager.default.fileExists(atPath: f.lock.path))
    }

    @Test func wrongOwnerCannotAcquireAnOverride() throws {
        let f = try GuardFixture()
        let p = try f.start(owner: getuid() + 1)
        p.waitUntilExit()
        #expect(p.terminationStatus == 23)
        #expect(f.text(f.events).isEmpty)
    }

    @Test func futureDatedLeaseCannotAcquireAnOverride() throws {
        let f = try GuardFixture()
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSinceNow: 60)], ofItemAtPath: f.lease.path)
        let p = try f.start()
        p.waitUntilExit()
        #expect(p.terminationStatus == 23)
        #expect(f.text(f.events).isEmpty)
    }

    @Test func externallyResetOverrideIsNotReenabled() throws {
        let f = try GuardFixture()
        let p = try f.start(seconds: 30)
        try f.waitForEnable()
        try "No".write(to: f.state, atomically: true, encoding: .utf8)
        p.waitUntilExit()
        #expect(f.text(f.events) == "enable\nrestore\n")
    }
    @Test func recoveryWaitsForTheLiveGuardToReleaseItsLock() throws {
        let f = try GuardFixture(closed: true)
        let p = try f.start(seconds: 30)
        defer {
            if p.isRunning { try? FileManager.default.removeItem(at: f.lease) }
            p.waitUntilExit()
        }
        try f.waitForEnable()
        Thread.sleep(forTimeInterval: 0.25)
        let (status, _) = try f.recover()
        #expect(status == 0)
        for _ in 0..<20 {
            if !p.isRunning { break }
            Thread.sleep(forTimeInterval: 0.01)
        }
        #expect(!p.isRunning)
        #expect(f.text(f.state) == "No")
        #expect(!FileManager.default.fileExists(atPath: f.lock.path))
    }

    @Test func recoveryRetainsTheLockWhenRestorationFails() throws {
        let f = try GuardFixture(initial: "Yes", failRestore: true)
        try FileManager.default.createDirectory(at: f.lock, withIntermediateDirectories: false)
        let (status, _) = try f.recover()
        #expect(status != 0)
        #expect(f.text(f.state) == "Yes")
        #expect(FileManager.default.fileExists(atPath: f.lock.path))
    }

    @Test func recoveryRejectsASymlinkedLockWithoutMutation() throws {
        let f = try GuardFixture(initial: "Yes")
        let target = f.folder.appendingPathComponent("unrelated")
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: false)
        try FileManager.default.createSymbolicLink(at: f.lock, withDestinationURL: target)
        let (status, _) = try f.recover()
        #expect(status != 0)
        #expect(f.text(f.events).isEmpty)
        #expect(FileManager.default.fileExists(atPath: target.path))
    }

    @Test func recoveryRestoresAStaleEmptyLock() throws {
        let f = try GuardFixture(initial: "Yes")
        try FileManager.default.createDirectory(at: f.lock, withIntermediateDirectories: false)
        let (status, _) = try f.recover()
        #expect(status == 0)
        #expect(f.text(f.state) == "No")
        #expect(!FileManager.default.fileExists(atPath: f.lock.path))
    }

    @Test func recoveryDoesNotSignalAReusedProcessID() throws {
        let f = try GuardFixture(initial: "Yes")
        let unrelated = Process()
        unrelated.executableURL = URL(fileURLWithPath: "/bin/sleep")
        unrelated.arguments = ["30"]
        try unrelated.run()
        defer {
            if unrelated.isRunning { unrelated.terminate() }
            unrelated.waitUntilExit()
        }
        try FileManager.default.createDirectory(at: f.lock, withIntermediateDirectories: false)
        try "\(unrelated.processIdentifier):different-start-identity".write(
            to: f.lock.appendingPathComponent("owner"), atomically: true, encoding: .utf8)
        let (status, _) = try f.recover()
        #expect(status == 0)
        #expect(unrelated.isRunning)
        #expect(f.text(f.state) == "No")
    }

    @Test(arguments: ["not-a-pid", "1:identity", "9:"])
    func recoveryRejectsMalformedOwnerRecords(_ record: String) throws {
        let f = try GuardFixture(initial: "Yes")
        try FileManager.default.createDirectory(at: f.lock, withIntermediateDirectories: false)
        try record.write(to: f.lock.appendingPathComponent("owner"), atomically: true, encoding: .utf8)
        let (status, _) = try f.recover()
        #expect(status != 0)
        #expect(f.text(f.events).isEmpty)
        #expect(FileManager.default.fileExists(atPath: f.lock.path))
    }

    @Test func guardLockIsPrivateAndBoundToItsProcess() throws {
        let f = try GuardFixture()
        let p = try f.start(seconds: 30)
        defer {
            try? FileManager.default.removeItem(at: f.lease)
            p.waitUntilExit()
        }
        try f.waitForEnable()
        let record = f.lock.appendingPathComponent("owner")
        let directoryAttributes = try FileManager.default.attributesOfItem(atPath: f.lock.path)
        let recordAttributes = try FileManager.default.attributesOfItem(atPath: record.path)
        #expect((directoryAttributes[.posixPermissions] as? NSNumber)?.intValue == 0o700)
        #expect((recordAttributes[.posixPermissions] as? NSNumber)?.intValue == 0o600)
        #expect(f.text(record).hasPrefix("\(p.processIdentifier):"))
    }

}
