import Darwin
import Foundation
import Testing

@testable import SessionCore

private final class TestPanel: BrightnessDevice {
    var value: Float = 0.45
    func read() throws -> Float { value }
    func write(_ value: Float) throws { self.value = value }
}

@Suite(.serialized)
struct SessionBoundaryTests {
    @Test func expiryWinsOverAnEquallyTimedWarmRequest() throws {
        let f = try GuardFixture()
        let panel = TestPanel()
        var now = 0.0
        let result = BrightnessGuard.run(
            lease: f.lease, seconds: 30, appPID: getpid(), makeDisplay: { panel },
            thermal: { .fair }, uptime: { now }, pause: { now += $0 },
            lowPowerEnabled: { false }, powerCleanup: {})
        #expect(result == 0)
        #expect(f.text(f.folder.appendingPathComponent("reason")) == "Timer finished")
        #expect(
            !FileManager.default.fileExists(atPath: f.folder.appendingPathComponent("low-power-request").path)
        )
        #expect(panel.value == 0.45)
    }

    @Test func reserveIsRecheckedAfterReadingProfiles() throws {
        let f = try GuardFixture()
        let tool = try String(contentsOf: f.pmset, encoding: .utf8)
        let transition =
            "printf \"Now drawing from 'Battery Power'\\n -InternalBattery-0 9%%; discharging;\\n\" > "
            + ProcessIO.shellQuote(f.power.path)
        let changed = tool.replacingOccurrences(of: "'-g custom')", with: "'-g custom') " + transition + ";")
        try changed.write(to: f.pmset, atomically: false, encoding: .utf8)
        let p = try f.start(seconds: 2)
        p.waitUntilExit()
        #expect(f.text(f.power).contains("9%"))
        #expect(p.terminationStatus == 27)
        #expect(f.text(f.events).isEmpty)
        #expect(f.text(f.state) == "No")
        #expect(!FileManager.default.fileExists(atPath: f.lock.path))
    }
}
