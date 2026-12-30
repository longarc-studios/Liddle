import Darwin
import Foundation
import Testing

@testable import SessionCore

private final class FakeDisplay: BrightnessDevice {
    var value: Float = 0.52
    var writes: [Float] = []
    var rejectDim = false
    var rejectRestore = false
    var beforeRestore: (() -> Void)?
    func read() throws -> Float { value }
    func write(_ value: Float) throws {
        if value != SessionPolicy.brightness { beforeRestore?() }
        if rejectDim && value == SessionPolicy.brightness { throw SessionError("Dimming rejected") }
        if rejectRestore && value != SessionPolicy.brightness { throw SessionError("Restoration rejected") }
        self.value = value
        writes.append(value)
    }
}

@Test func brightnessRestorationFollowsPowerModeCleanup() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(
        "liddle-restoration-order-test.\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: folder) }
    let lease = folder.appendingPathComponent("lease")
    try makeLease(at: lease)
    let display = FakeDisplay()
    var powerModePending = true
    var checks = 0
    display.beforeRestore = { #expect(!powerModePending) }
    _ = BrightnessGuard.run(
        lease: lease, seconds: 30, appPID: getpid(), makeDisplay: { display },
        thermal: {
            checks += 1
            return checks == 1 ? .nominal : .serious
        },
        powerCleanup: {
            #expect(!FileManager.default.fileExists(atPath: lease.path))
            powerModePending = false
            display.value += 0.04
        })
    #expect(!powerModePending)
    #expect(display.value == 0.52)
    #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("display-restored").path))
}

@Test func initialThermalPressureNeverDimsTheDisplay() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(
        "lids-hot-test.\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: folder) }
    let lease = folder.appendingPathComponent("lease")
    try makeLease(at: lease)
    let display = FakeDisplay()
    let result = BrightnessGuard.run(
        lease: lease, seconds: 30, appPID: getpid(),
        makeDisplay: { display }, thermal: { .critical }, powerCleanup: {})
    #expect(result == 1)
    #expect(!display.writes.contains(SessionPolicy.brightness))
    #expect(!FileManager.default.fileExists(atPath: lease.path))
}

@Test func powerCleanupWaitsForReleaseAndDisplaySettling() throws {
    var elapsed = 0.0
    var settledAfterRelease = false
    try BrightnessGuard.waitForPowerCleanup(
        lockPresent: { elapsed < 0.3 },
        pause: { seconds in
            if seconds >= 0.5 { settledAfterRelease = elapsed >= 0.3 }
            elapsed += seconds
        })
    #expect(settledAfterRelease)
    #expect(elapsed >= 0.79 && elapsed < 1)
}

@Test func powerCleanupWaitHasAFiniteLimit() {
    var elapsed = 0.0
    #expect(throws: (any Error).self) {
        try BrightnessGuard.waitForPowerCleanup(
            lockPresent: { true }, pause: { elapsed += $0 })
    }
    #expect(elapsed > 0 && elapsed <= 15.1)
}

@Test func anotherGuardDuringSettlingCannotConfirmCleanup() {
    var checks = 0
    #expect(throws: (any Error).self) {
        try BrightnessGuard.waitForPowerCleanup(
            lockPresent: {
                checks += 1
                return checks > 1
            }, pause: { _ in })
    }
}

@Test func failedPowerCleanupRestoresBrightnessWithoutClearingRecovery() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(
        "liddle-power-cleanup-test.\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: folder) }
    let lease = folder.appendingPathComponent("lease")
    try makeLease(at: lease)
    let display = FakeDisplay()
    var checks = 0
    _ = BrightnessGuard.run(
        lease: lease, seconds: 30, appPID: getpid(), makeDisplay: { display },
        thermal: {
            checks += 1
            return checks == 1 ? .nominal : .serious
        },
        powerCleanup: { throw SessionError("Power cleanup not confirmed") })
    #expect(display.value == 0.52)
    #expect(!FileManager.default.fileExists(atPath: lease.path))
    #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent("display-restored").path))
    #expect(
        try String(contentsOf: folder.appendingPathComponent("display-error"), encoding: .utf8)
            == "Power cleanup not confirmed")
}

@Test func staleBrightnessLeaseNeverOpensTheDisplay() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(
        "lids-stale-test.\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: folder) }
    let lease = folder.appendingPathComponent("lease")
    try makeLease(at: lease)
    try FileManager.default.setAttributes(
        [.modificationDate: Date(timeIntervalSinceNow: -30)], ofItemAtPath: lease.path)
    var opened = false
    let result = BrightnessGuard.run(
        lease: lease, seconds: 30, appPID: getpid(),
        makeDisplay: {
            opened = true
            return FakeDisplay()
        }, thermal: { .nominal }, powerCleanup: {})
    #expect(result == 3)
    #expect(!opened)
}

@Test func failedBrightnessRestorationDoesNotClaimSuccess() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(
        "lids-restore-test.\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: folder) }
    let lease = folder.appendingPathComponent("lease")
    try makeLease(at: lease)
    let display = FakeDisplay()
    display.rejectRestore = true
    var checks = 0
    _ = BrightnessGuard.run(
        lease: lease, seconds: 30, appPID: getpid(),
        makeDisplay: { display },
        thermal: {
            checks += 1
            return checks == 1 ? .nominal : .serious
        }, powerCleanup: {})
    #expect(!FileManager.default.fileExists(atPath: lease.path))
    #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent("display-restored").path))
    #expect(
        try String(contentsOf: folder.appendingPathComponent("display-error"), encoding: .utf8)
            == "Restoration rejected")
}

@Test func symlinkHeartbeatIsNotFresh() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(
        "lids-link-test.\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: folder) }
    let file = folder.appendingPathComponent("file")
    let lease = folder.appendingPathComponent("lease")
    try makeLease(at: file)
    try FileManager.default.createSymbolicLink(at: lease, withDestinationURL: file)
    #expect(!SessionPolicy.leaseIsFresh(at: lease))
    #expect(SessionPolicy.leaseIsFresh(at: file))
}

@Test func thermalCutoffEndsLeaseAndRestoresBrightness() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(
        "lid-session-thermal-test.\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: folder) }
    let lease = folder.appendingPathComponent("lease")
    try makeLease(at: lease)
    let display = FakeDisplay()
    var checks = 0
    let result = BrightnessGuard.run(
        lease: lease, seconds: 30, appPID: getpid(),
        makeDisplay: { display },
        thermal: {
            checks += 1
            return checks == 1 ? .nominal : .serious
        }, powerCleanup: {})
    #expect(result == 0)
    #expect(!FileManager.default.fileExists(atPath: lease.path))
    #expect(display.writes == [SessionPolicy.brightness, 0.52])
    #expect(
        try String(contentsOf: folder.appendingPathComponent("reason"), encoding: .utf8)
            == "Mac became too warm")
    #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("display-restored").path))
}

@Test func rejectedDimmingEndsLeaseAndRestoresBaseline() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(
        "lid-session-dim-test.\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: folder) }
    let lease = folder.appendingPathComponent("lease")
    try makeLease(at: lease)
    let display = FakeDisplay()
    display.rejectDim = true
    let result = BrightnessGuard.run(
        lease: lease, seconds: 30, appPID: getpid(),
        makeDisplay: { display }, thermal: { .nominal }, powerCleanup: {})
    #expect(result == 1)
    #expect(!FileManager.default.fileExists(atPath: lease.path))
    #expect(display.writes == [0.52])
    #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent("display-ready").path))
    #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("display-restored").path))
}

@Test func sustainedWarmthProducesOnePrivateDataOnlyRequest() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(
        "liddle-warm-test.\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: folder) }
    let lease = folder.appendingPathComponent("lease")
    try makeLease(at: lease)
    let display = FakeDisplay()
    var now = 0.0
    var firstRequest: Double?
    let request = folder.appendingPathComponent("low-power-request")
    let result = BrightnessGuard.run(
        lease: lease, seconds: 40, appPID: getpid(), makeDisplay: { display },
        thermal: { .fair }, uptime: { now },
        pause: { seconds in
            if firstRequest == nil, FileManager.default.fileExists(atPath: request.path) {
                firstRequest = now
            }
            now += seconds
        }, lowPowerEnabled: { true }, powerCleanup: {})
    #expect(result == 0)
    #expect(firstRequest == 30)
    #expect(try Data(contentsOf: request).isEmpty)
    let attributes = try FileManager.default.attributesOfItem(atPath: request.path)
    #expect((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o600)
    #expect(display.value == 0.52)
    #expect(!FileManager.default.fileExists(atPath: lease.path))
}

@Test func failedLowPowerConfirmationEndsAndRestoresTheDisplay() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(
        "liddle-mode-confirm-test.\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: folder) }
    let lease = folder.appendingPathComponent("lease")
    try makeLease(at: lease)
    let display = FakeDisplay()
    var now = 0.0
    let result = BrightnessGuard.run(
        lease: lease, seconds: 60, appPID: getpid(), makeDisplay: { display },
        thermal: { .fair }, uptime: { now }, pause: { now += $0 }, lowPowerEnabled: { false },
        powerCleanup: {})
    #expect(result == 1)
    #expect(now == 35)
    #expect(display.value == 0.52)
    #expect(!FileManager.default.fileExists(atPath: lease.path))
    #expect(
        try String(contentsOf: folder.appendingPathComponent("display-error"), encoding: .utf8).contains(
            "Low Power Mode could not be confirmed"))
}
