import Darwin
import Foundation
import Testing

@testable import SessionCore

@Suite
struct RecoveryTests {
    @Test func onlyFreshPrivateLeasesCanBeRenewed() throws {
        let f = try GuardFixture()
        try Data().write(to: f.lease)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: f.lease.path)
        #expect(SessionFiles.renew(f.lease))
        let future = Date(timeIntervalSinceNow: 15)
        #expect(!SessionFiles.renew(f.lease, now: future))
        #expect(!SessionFiles.renew(f.lease, now: Date(timeIntervalSinceNow: -10)))
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: f.lease.path)
        #expect(!SessionFiles.renew(f.lease))
        try FileManager.default.removeItem(at: f.lease)
        #expect(!SessionFiles.renew(f.lease))
        #expect(!FileManager.default.fileExists(atPath: f.lease.path))
    }

    @Test func receiptsAreSmallRegularFiles() throws {
        let f = try GuardFixture()
        try Data("restored".utf8).write(to: f.lease)
        #expect(SessionFiles.message(at: f.lease) == "restored")
        #expect(!SessionFiles.renew(f.lease))
        try Data(repeating: 65, count: 1025).write(to: f.lease)
        #expect(SessionFiles.message(at: f.lease) == nil)
        try FileManager.default.removeItem(at: f.lease)
        try FileManager.default.createSymbolicLink(at: f.lease, withDestinationURL: f.events)
        #expect(SessionFiles.message(at: f.lease) == nil)
        #expect(!SessionFiles.renew(f.lease))
        try FileManager.default.removeItem(at: f.lease)
        let status = mkfifo(f.lease.path, 0o600)
        #expect(status == 0)
        #expect(SessionFiles.message(at: f.lease) == nil)
    }

    @Test func onlyMatchingPowerSettingsPermitKeepingCurrentBrightness() throws {
        let f = try GuardFixture()
        let modes = f.baselineModes
        let saved = try RecoverySnapshot(brightness: 0.5, modes: modes.encoded())
        let changed = try PowerModeSnapshot(battery: PowerModeProfile(lowPower: true), charger: modes.charger)
        #expect(saved.canKeepBrightness(current: 0.72, currentModes: modes, resourcesReleased: true))
        #expect(!saved.canKeepBrightness(current: 0.72, currentModes: changed, resourcesReleased: true))
        #expect(!saved.canKeepBrightness(current: 0.72, currentModes: modes, resourcesReleased: false))
        #expect(!saved.canKeepBrightness(current: .nan, currentModes: modes, resourcesReleased: true))
        let legacy = try RecoverySnapshot(brightness: 0.7, modes: nil)
        #expect(!legacy.canKeepBrightness(current: 0.7, currentModes: modes, resourcesReleased: true))
    }

    @Test func rejectInvalidPreferencesBeforeRequestingAuthorization() {
        for value: Any in [false, true, -0.1, 1.1, Double.nan, Double.infinity, "0.5"] as [Any] {
            #expect(throws: (any Error).self) { try RecoverySnapshot(brightness: value, modes: nil) }
        }
        #expect(throws: (any Error).self) { try RecoverySnapshot(brightness: 0.5, modes: "0") }
        #expect(throws: (any Error).self) { try RecoverySnapshot(brightness: 0.5, modes: Data()) }
    }

    @Test func aBlockedRestartLooksDifferentFromIdle() {
        #expect(SessionPhase.recoveryRequired.title != SessionPhase.idle.title)
    }
}
