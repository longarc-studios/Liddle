import Darwin
import Foundation

@testable import SessionCore

func makeLease(at url: URL) throws {
    guard
        FileManager.default.createFile(
            atPath: url.path, contents: Data(), attributes: [.posixPermissions: 0o600])
    else { throw SessionError("Failed to create the test heartbeat.") }
}

final class GuardFixture {
    let folder: URL
    let lease: URL
    let state: URL
    let power: URL
    let events: URL
    let lock: URL
    let pmset: URL
    let ioreg: URL
    let powerReadReady: URL
    let powerReadRelease: URL
    let modes: URL
    let baselineModes: PowerModeSnapshot

    init(
        initial: String = "No", battery: Int? = nil, closed: Bool = false, failRestore: Bool = false,
        powerText: String? = nil, blockPowerRead: Bool = false,
        batteryLow: Bool = false, chargerLow: Bool = false,
        batteryHigh: Bool? = nil, chargerHigh: Bool? = nil,
        modeText: String? = nil, failLowPower: Bool = false, failModeRestore: Bool = false,
        failChargerLowPower: Bool = false
    ) throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(
            "lid-session-test.\(UUID().uuidString)")
        try FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        lease = folder.appendingPathComponent("lease")
        state = folder.appendingPathComponent("state")
        power = folder.appendingPathComponent("power")
        events = folder.appendingPathComponent("events")
        lock = folder.appendingPathComponent("lock")
        pmset = folder.appendingPathComponent("pmset")
        ioreg = folder.appendingPathComponent("ioreg")
        powerReadReady = folder.appendingPathComponent("power-read-ready")
        powerReadRelease = folder.appendingPathComponent("power-read-release")
        modes = folder.appendingPathComponent("modes")
        baselineModes = try PowerModeSnapshot(
            battery: PowerModeProfile(lowPower: batteryLow, highPower: batteryHigh),
            charger: PowerModeProfile(lowPower: chargerLow, highPower: chargerHigh))
        try makeLease(at: lease)
        try initial.write(to: state, atomically: true, encoding: .utf8)
        try "".write(to: events, atomically: true, encoding: .utf8)
        let batteryHighLine = batteryHigh.map { " highpowermode \($0 ? 1 : 0)\n" } ?? ""
        let chargerHighLine = chargerHigh.map { " highpowermode \($0 ? 1 : 0)\n" } ?? ""
        try
            (modeText ?? "Battery Power:\n lowpowermode \(batteryLow ? 1 : 0)\n"
            + batteryHighLine + "AC Power:\n lowpowermode \(chargerLow ? 1 : 0)\n"
            + chargerHighLine).write(to: modes, atomically: true, encoding: .utf8)
        try
            (powerText ?? battery.map {
                "Now drawing from 'Battery Power'\n -InternalBattery-0  \($0)%; discharging;\n"
            }
            ?? "Now drawing from 'AC Power'\n -InternalBattery-0  80%; charging;\n")
            .write(to: power, atomically: true, encoding: .utf8)
        let q = ProcessIO.shellQuote
        let powerBarrier =
            blockPowerRead
            ? "printf ready > " + q(powerReadReady.path)
                + "; while [ ! -f " + q(powerReadRelease.path) + " ]; do /bin/sleep 0.01; done; "
            : ""
        let mockPower = """
            #!/bin/bash
            set -eu
            case "$*" in
              '-a disablesleep 1') echo enable >> \(q(events.path)); printf Yes > \(q(state.path));;
              '-a disablesleep 0') echo restore >> \(q(events.path)); \(failRestore ? "exit 1" : "printf No > " + q(state.path));;
              '-g batt') \(powerBarrier)/bin/cat \(q(power.path));;
              '-g custom') /bin/cat \(q(modes.path));;
              'sleepnow') echo sleep >> \(q(events.path));;
              -b*|-c*)
                [ "$2" = lowpowermode ] || exit 2
                case "$3" in 0|1) ;; *) exit 2;; esac
                \(failLowPower ? "[ \"$3\" != 1 ] || exit 1" : ":")
                \(failChargerLowPower ? "[ \"$1:$3\" != -c:1 ] || exit 1" : ":")
                \(failModeRestore ? "[ \"$3\" != 0 ] || exit 1" : ":")
                echo "low$1:$3" >> \(q(events.path))
                high=keep
                if [ "$#" = 5 ]; then [ "$4" = highpowermode ] || exit 2; high="$5"; fi
                /usr/bin/awk -v source="$1" -v low="$3" -v high="$high" '
                    /^Battery Power:/ { current="-b" }
                    /^AC Power:/ { current="-c" }
                    current == source && $1 == "lowpowermode" { $2=low }
                    current == source && $1 == "highpowermode" && high != "keep" { $2=high }
                    { print }
                ' \(q(modes.path)) > \(q(modes.path)).next
                /bin/mv \(q(modes.path)).next \(q(modes.path));;
              *) exit 2;;
            esac
            """
        try mockPower.write(to: pmset, atomically: true, encoding: .utf8)
        let mockRegistry = """
            #!/bin/bash
            printf '"SleepDisabled" = %s\\n"AppleClamshellState" = \(closed ? "Yes" : "No")\\n' "$(/bin/cat \(q(state.path)))"
            """
        try mockRegistry.write(to: ioreg, atomically: true, encoding: .utf8)
        for file in [pmset, ioreg] {
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
        }
    }

    deinit { try? FileManager.default.removeItem(at: folder) }

    func start(
        seconds: Int = 1, pid: Int32 = getpid(), owner: UInt32 = getuid(), frozenClock: Bool = false,
        rawArguments: [String]? = nil, inheritedIgnoredTermination: Bool = false
    )
        throws -> Process
    {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        var program = GuardProgram.script(
            commands: .init(pmset: pmset.path, ioreg: ioreg.path, lock: lock.path))
        if frozenClock {
            // Freeze only this fixture's wall clock; never change the Mac clock.
            program = program.replacingOccurrences(
                of: "/bin/date +%s", with: "printf '%s' \(Int(Date().timeIntervalSince1970))")
        }
        let arguments =
            [program, "--"]
            + (rawArguments ?? [String(pid), lease.path, String(seconds), String(owner)]
                + baselineModes.arguments)
        process.arguments =
            inheritedIgnoredTermination
            ? ["-c", "trap '' TERM\nexec /bin/bash -c \"$@\"", "--"] + arguments
            : ["-c"] + arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        return process
    }

    func text(_ file: URL) -> String { (try? String(contentsOf: file, encoding: .utf8)) ?? "" }

    func recover(modes: PowerModeSnapshot? = nil) throws -> (Int32, String) {
        try ProcessIO.run(
            "/bin/bash",
            [
                "-c",
                GuardProgram.recoveryScript(
                    commands: .init(pmset: pmset.path, ioreg: ioreg.path, lock: lock.path), modes: modes),
            ])
    }

    func waitForEnable() throws {
        for _ in 0..<250 {
            if text(state) == "Yes" { return }
            Thread.sleep(forTimeInterval: 0.02)
        }
        throw SessionError("Test guard did not enable.")
    }

    func waitForPowerRead() throws {
        for _ in 0..<250 {
            if FileManager.default.fileExists(atPath: powerReadReady.path) { return }
            Thread.sleep(forTimeInterval: 0.02)
        }
        throw SessionError("Test guard did not reach the power-read barrier.")
    }

    func releasePowerRead() throws { try Data().write(to: powerReadRelease) }
}
