import Darwin
import Foundation
import Testing

@testable import SessionCore

private final class FakeDisplay: BrightnessDevice {
    var value: Float = 0.52
    var writes: [Float] = []
    var rejectDim = false
    var rejectRestore = false
    func read() throws -> Float { value }
    func write(_ value: Float) throws {
        if rejectDim && value == SessionPolicy.brightness { throw SessionError("Dimming rejected") }
        if rejectRestore && value != SessionPolicy.brightness { throw SessionError("Restoration rejected") }
        self.value = value
        writes.append(value)
    }
}

@Test func initialThermalPressureNeverDimsTheDisplay() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(
        "lids-hot-test.\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: folder) }
    let lease = folder.appendingPathComponent("lease")
    try Data().write(to: lease)
    let display = FakeDisplay()
    let result = BrightnessGuard.run(
        lease: lease, seconds: 30, appPID: getpid(),
        makeDisplay: { display }, thermal: { .critical })
    #expect(result == 1)
    #expect(!display.writes.contains(SessionPolicy.brightness))
    #expect(!FileManager.default.fileExists(atPath: lease.path))
}

@Test func staleBrightnessLeaseNeverOpensTheDisplay() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(
        "lids-stale-test.\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: folder) }
    let lease = folder.appendingPathComponent("lease")
    try Data().write(to: lease)
    try FileManager.default.setAttributes(
        [.modificationDate: Date(timeIntervalSinceNow: -30)], ofItemAtPath: lease.path)
    var opened = false
    let result = BrightnessGuard.run(
        lease: lease, seconds: 30, appPID: getpid(),
        makeDisplay: {
            opened = true
            return FakeDisplay()
        }, thermal: { .nominal })
    #expect(result == 3)
    #expect(!opened)
}

@Test func failedBrightnessRestorationDoesNotClaimSuccess() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(
        "lids-restore-test.\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: folder) }
    let lease = folder.appendingPathComponent("lease")
    try Data().write(to: lease)
    let display = FakeDisplay()
    display.rejectRestore = true
    var checks = 0
    _ = BrightnessGuard.run(
        lease: lease, seconds: 30, appPID: getpid(),
        makeDisplay: { display },
        thermal: {
            checks += 1
            return checks == 1 ? .nominal : .serious
        })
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
    try Data().write(to: file)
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
    try Data().write(to: lease)
    let display = FakeDisplay()
    var checks = 0
    let result = BrightnessGuard.run(
        lease: lease, seconds: 30, appPID: getpid(),
        makeDisplay: { display },
        thermal: {
            checks += 1
            return checks == 1 ? .nominal : .serious
        })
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
    try Data().write(to: lease)
    let display = FakeDisplay()
    display.rejectDim = true
    let result = BrightnessGuard.run(
        lease: lease, seconds: 30, appPID: getpid(),
        makeDisplay: { display }, thermal: { .nominal })
    #expect(result == 1)
    #expect(!FileManager.default.fileExists(atPath: lease.path))
    #expect(display.writes == [0.52])
    #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent("display-ready").path))
    #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("display-restored").path))
}
