import Foundation
import Testing

@testable import SessionCore

@Suite(.serialized) struct PowerModeTests {
    private func waitFor(_ predicate: () -> Bool) throws {
        let deadline = ProcessInfo.processInfo.systemUptime + 5
        while ProcessInfo.processInfo.systemUptime < deadline {
            if predicate() { return }
            Thread.sleep(forTimeInterval: 0.02)
        }
        throw SessionError("The mock mode transition was not observed.")
    }

    private func request(_ f: GuardFixture) throws {
        try makeLease(at: f.folder.appendingPathComponent("low-power-request"))
    }

    private func modes(_ f: GuardFixture) throws -> PowerModeSnapshot {
        try PowerModeSnapshot.parse(f.text(f.modes))
    }

    @Test func snapshotRoundTripsAsymmetricProfiles() throws {
        let f = try GuardFixture(batteryLow: true, chargerHigh: true)
        let snapshot = try modes(f)
        #expect(snapshot == f.baselineModes)
        #expect(snapshot.arguments == ["1", "-", "0", "1"])
        #expect(try PowerModeSnapshot.decode(snapshot.encoded()) == snapshot)
    }

    @Test(arguments: ["", "2", "01", "-1", "1x", "1;id", "true", "1 0", "1\u{00a0}"])
    func malformedModeTokensAreRejectedBySwiftAndTheShell(_ token: String) throws {
        let text = "Battery Power:\n lowpowermode \(token)\nAC Power:\n lowpowermode 0\n"
        #expect(throws: (any Error).self) { try PowerModeSnapshot.parse(text) }
        let f = try GuardFixture(modeText: text)
        let p = try f.start()
        p.waitUntilExit()
        #expect(p.terminationStatus == 28)
        #expect(f.text(f.events).isEmpty)
        #expect(!FileManager.default.fileExists(atPath: f.lock.path))
    }

    @Test func duplicateSourcesAndSettingsCannotBeAccepted() throws {
        for text in [
            "Battery Power:\n lowpowermode 0\n lowpowermode 1\nAC Power:\n lowpowermode 0\n",
            "Battery Power:\n lowpowermode 0\nBattery Power:\n lowpowermode 0\nAC Power:\n lowpowermode 0\n",
        ] {
            #expect(throws: (any Error).self) { try PowerModeSnapshot.parse(text) }
            let f = try GuardFixture(modeText: text)
            let p = try f.start()
            p.waitUntilExit()
            #expect(p.terminationStatus == 28)
            #expect(f.text(f.events).isEmpty)
        }
    }

    @Test func requestEnablesBothProfilesAndRestoresTheirOriginalValues() throws {
        let f = try GuardFixture(batteryLow: true, chargerHigh: true)
        let p = try f.start(seconds: 30)
        defer {
            try? FileManager.default.removeItem(at: f.lease)
            p.waitUntilExit()
        }
        try f.waitForEnable()
        try request(f)
        try waitFor { f.text(f.events).contains("low-c:1") }
        try waitFor { (try? self.modes(f).charger.lowPower) == true }
        #expect(try modes(f).battery.lowPower)
        #expect(try modes(f).charger.highPower == false)
        try FileManager.default.removeItem(at: f.lease)
        p.waitUntilExit()
        #expect(p.terminationStatus == 0)
        #expect(try modes(f) == f.baselineModes)
        #expect(!f.text(f.events).contains("low-b:0"))
        #expect(!FileManager.default.fileExists(atPath: f.lock.path))
    }

    @Test func existingLowPowerModeIsNeverTurnedOff() throws {
        let f = try GuardFixture(batteryLow: true, chargerLow: true)
        let p = try f.start(seconds: 3)
        try f.waitForEnable()
        try request(f)
        p.waitUntilExit()
        #expect(p.terminationStatus == 0)
        #expect(try modes(f) == f.baselineModes)
        #expect(!f.text(f.events).contains("low-"))
    }

    @Test func modeChangesBeforeActivationDoNotChangeSleep() throws {
        let f = try GuardFixture(modeText: "Battery Power:\n lowpowermode 1\nAC Power:\n lowpowermode 0\n")
        let p = try f.start()
        p.waitUntilExit()
        #expect(p.terminationStatus == 28)
        #expect(f.text(f.events).isEmpty)
        #expect(f.text(f.state) == "No")
    }

    @Test func userChangesBeforeTheRequestArePreserved() throws {
        let f = try GuardFixture()
        let p = try f.start(seconds: 10)
        defer {
            try? FileManager.default.removeItem(at: f.lease)
            p.waitUntilExit()
        }
        try f.waitForEnable()
        try "Battery Power:\n lowpowermode 1\nAC Power:\n lowpowermode 0\n".write(
            to: f.modes, atomically: true, encoding: .utf8)
        try request(f)
        p.waitUntilExit()
        #expect(f.text(f.state) == "No")
        #expect(try modes(f).battery.lowPower)
        #expect(!f.text(f.events).contains("low-"))
    }

    @Test func failedModeRestorationRetainsRecoveryAuthority() throws {
        let f = try GuardFixture(failModeRestore: true)
        let p = try f.start(seconds: 3)
        try f.waitForEnable()
        try request(f)
        p.waitUntilExit()
        #expect(p.terminationStatus == 32)
        #expect(f.text(f.state) == "No")
        #expect(FileManager.default.fileExists(atPath: f.lock.path))
        #expect(try modes(f).battery.lowPower)
    }

    @Test func staleGuardRecoveryRestoresSavedModes() throws {
        let f = try GuardFixture()
        try "Battery Power:\n lowpowermode 1\nAC Power:\n lowpowermode 1\n".write(
            to: f.modes, atomically: true, encoding: .utf8)
        try FileManager.default.createDirectory(at: f.lock, withIntermediateDirectories: false)
        let (status, _) = try f.recover(modes: f.baselineModes)
        #expect(status == 0)
        #expect(try modes(f) == f.baselineModes)
        #expect(!FileManager.default.fileExists(atPath: f.lock.path))
    }

    @Test func partialModeActivationRollsBackBeforeReleasingTheLock() throws {
        let f = try GuardFixture(failChargerLowPower: true)
        let p = try f.start(seconds: 5)
        try f.waitForEnable()
        try request(f)
        p.waitUntilExit()
        #expect(p.terminationStatus == 0)
        #expect(f.text(f.events).contains("low-b:1\n"))
        #expect(f.text(f.events).contains("low-b:0\n"))
        #expect(try modes(f) == f.baselineModes)
        #expect(f.text(f.state) == "No")
        #expect(!FileManager.default.fileExists(atPath: f.lock.path))
    }

    @Test func laterExternalModeChoiceIsPreserved() throws {
        let f = try GuardFixture(batteryHigh: false, chargerHigh: false)
        let p = try f.start(seconds: 10)
        defer {
            try? FileManager.default.removeItem(at: f.lease)
            p.waitUntilExit()
        }
        try f.waitForEnable()
        try request(f)
        try waitFor { (try? self.modes(f).charger.lowPower) == true }
        try
            "Battery Power:\n lowpowermode 0\n highpowermode 1\nAC Power:\n lowpowermode 1\n highpowermode 0\n"
            .write(to: f.modes, atomically: true, encoding: .utf8)
        p.waitUntilExit()
        let result = try modes(f)
        #expect(result.battery.lowPower == false)
        #expect(result.battery.highPower == true)
        #expect(result.charger == f.baselineModes.charger)
        #expect(!f.text(f.events).contains("low-b:0"))
        #expect(!FileManager.default.fileExists(atPath: f.lock.path))
    }

    enum InvalidRequest: CaseIterable {
        case shared, readOnly, extraLink
    }

    @Test(arguments: InvalidRequest.allCases)
    func requestsMustBePrivateAndSingleLinked(_ kind: InvalidRequest) throws {
        let f = try GuardFixture()
        let marker = f.folder.appendingPathComponent("low-power-request")
        try request(f)
        switch kind {
        case .extraLink:
            try FileManager.default.linkItem(at: marker, to: f.folder.appendingPathComponent("copy"))
        case .shared, .readOnly:
            try FileManager.default.setAttributes(
                [.posixPermissions: kind == .shared ? 0o644 : 0o400], ofItemAtPath: marker.path)
        }
        let p = try f.start(seconds: 2)
        p.waitUntilExit()
        #expect(f.text(f.events) == "enable\nrestore\n")
        #expect(try modes(f) == f.baselineModes)
        #expect(f.text(f.state) == "No")
        #expect(!FileManager.default.fileExists(atPath: f.lock.path))
    }

    @Test func nonemptyRequestsAreRejectedWithoutReadingTheirContents() throws {
        let f = try GuardFixture()
        let p = try f.start(seconds: 5)
        try f.waitForEnable()
        try Data(repeating: 65, count: 4096).write(to: f.folder.appendingPathComponent("low-power-request"))
        p.waitUntilExit()
        #expect(!f.text(f.events).contains("low-"))
        #expect(f.text(f.state) == "No")
        #expect(!FileManager.default.fileExists(atPath: f.lock.path))
    }

    @Test func invalidSavedModeDataCannotBecomePrivilegedArguments() {
        for data in [
            Data(repeating: 65, count: 513), Data("{}".utf8),
            Data("{\"battery\":{\"lowPower\":1},\"charger\":{\"lowPower\":false}}".utf8),
            Data(
                "{\"battery\":{\"lowPower\":true,\"highPower\":true},\"charger\":{\"lowPower\":false}}".utf8),
        ] {
            #expect(throws: (any Error).self) { try PowerModeSnapshot.decode(data) }
        }
    }

    @Test func symlinkedRequestEndsWithoutAModeWrite() throws {
        let f = try GuardFixture()
        let p = try f.start(seconds: 2)
        try f.waitForEnable()
        let target = f.folder.appendingPathComponent("request-data")
        try Data("enable".utf8).write(to: target)
        try FileManager.default.createSymbolicLink(
            at: f.folder.appendingPathComponent("low-power-request"), withDestinationURL: target)
        p.waitUntilExit()
        #expect(!f.text(f.events).contains("low-"))
        #expect(f.text(f.state) == "No")
    }
}
