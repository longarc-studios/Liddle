import Darwin
import Foundation
import Testing

@testable import SessionCore

private struct FuzzRandom {
    var state: UInt64

    mutating func index(_ count: Int) -> Int {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return Int((state >> 32) % UInt64(count))
    }
}

private enum ModelState: Int, CaseIterable {
    case idle, authorizing, verifying, active, ending, recoveryRequired, recovering

    init(_ phase: SessionPhase) {
        switch phase {
        case .idle: self = .idle
        case .authorizing: self = .authorizing
        case .verifying: self = .verifying
        case .active: self = .active
        case .ending: self = .ending
        case .recoveryRequired: self = .recoveryRequired
        case .recovering: self = .recovering
        }
    }
}

private enum ModelEvent: Int, CaseIterable {
    case start, authorize, activate, end, finishEnding, recover, finishRecovery, requireRecovery

    var requiresIdentity: Bool {
        [.authorize, .activate, .finishEnding, .finishRecovery].contains(self)
    }
}

private let transitions: [ModelEvent: [ModelState: ModelState]] = [
    .start: [.idle: .authorizing],
    .authorize: [.authorizing: .verifying],
    .activate: [.verifying: .active],
    .end: [.authorizing: .ending, .verifying: .ending, .active: .ending],
    .finishEnding: [.ending: .idle],
    .recover: [.recoveryRequired: .recovering],
    .finishRecovery: [.recovering: .idle],
    .requireRecovery: [.idle: .recoveryRequired],
]

@Suite(.serialized)
struct FuzzTests {
    @Test func generatedLifecycleHistoriesPreserveIntentAndIdentity() {
        var visited = Set<ModelState>()
        var acceptedCount = 0
        var rejectedCount = 0
        var checked = 0
        for seed in 1...64 {
            var random = FuzzRandom(state: UInt64(seed))
            var value = SessionLifecycle()
            var history: [UUID] = []
            for step in 0..<4096 {
                let before = value.phase
                let state = ModelState(before)
                visited.insert(state)
                let event = ModelEvent.allCases[random.index(ModelEvent.allCases.count)]
                let matching = random.index(2) == 0
                let restored = random.index(2) == 0
                let old = history.filter { $0 != before.operationID }
                let foreign = old.isEmpty ? UUID() : old[random.index(old.count)]
                let id = matching ? before.operationID ?? UUID() : foreign
                let allowed = !event.requiresIdentity || (matching && before.operationID != nil)
                let target = allowed ? transitions[event]?[state] : nil
                let expectedAccepted = target != nil
                var expected = target ?? state
                if expectedAccepted && [.finishEnding, .finishRecovery].contains(event) && !restored {
                    expected = .recoveryRequired
                }
                let mayAuthorize =
                    !restored && matching && before.operationID != nil
                    && [.authorizing, .recovering].contains(state)
                guard value.allowsAuthorization(for: id, terminationRequested: restored) == mayAuthorize
                else {
                    Issue.record("Authorization intent mismatch at seed \(seed), step \(step)")
                    return
                }
                let accepted: Bool
                switch event {
                case .start:
                    accepted = value.start() != nil
                case .authorize:
                    accepted = value.authorizationSucceeded(for: id)
                case .activate:
                    accepted = value.activate(for: id)
                case .end:
                    accepted = value.end()
                case .finishEnding:
                    accepted = value.finishEnding(for: id, restored: restored)
                case .recover:
                    accepted = value.recover() != nil
                case .finishRecovery:
                    accepted = value.finishRecovery(for: id, restored: restored)
                case .requireRecovery:
                    value.requireRecovery()
                    accepted = value.phase != before
                }
                let sameOperation =
                    [.idle, .recoveryRequired].contains(expected)
                    || [.start, .recover].contains(event) || value.phase.operationID == before.operationID
                guard accepted == expectedAccepted, ModelState(value.phase) == expected,
                    accepted || value.phase == before, sameOperation
                else {
                    Issue.record(
                        "Lifecycle mismatch at seed \(seed), step \(step), event \(event), state \(state)")
                    return
                }
                guard value.isActive == (expected == .active),
                    value.needsRecovery == [.recoveryRequired, .recovering].contains(expected),
                    value.isMonitoringSession == [.authorizing, .verifying, .active].contains(expected),
                    value.hasAuthorization == [.verifying, .active].contains(expected),
                    value.isBusy == [.authorizing, .verifying, .ending, .recovering].contains(expected)
                else {
                    Issue.record("Lifecycle intent mismatch at seed \(seed), step \(step)")
                    return
                }
                if let id = value.phase.operationID, !history.contains(id) {
                    history.append(id)
                    if history.count > 16 { history.removeFirst() }
                }
                acceptedCount += accepted ? 1 : 0
                rejectedCount += accepted ? 0 : 1
                checked += 1
            }
        }
        #expect(visited == Set(ModelState.allCases))
        #expect(checked == 262_144)
        #expect(acceptedCount > 0 && rejectedCount > 0)
        print(
            "Lifecycle fuzz: \(checked) events, 64 seeds, \(visited.count) states, \(acceptedCount) accepted, \(rejectedCount) rejected"
        )
    }

    @Test func generatedNumericGuardArgumentsFailBeforeMutation() throws {
        var random = FuzzRandom(state: 0x4C49_4453)
        let f = try GuardFixture()
        let malformed = [
            "", "-1", "+1", "1.5", "1e99", "0x10", "1;exit", "$(false)", "\n", "∞",
            String(repeating: "9", count: 256),
        ]
        for _ in 0..<96 {
            var args = [String(getpid()), f.lease.path, "1", String(getuid())]
            let field = [0, 2, 3][random.index(3)]
            args[field] = malformed[random.index(malformed.count)]
            try FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: f.lease.path)
            let p = try f.start(rawArguments: args)
            p.waitUntilExit()
            #expect(p.terminationStatus != 0)
            #expect(f.text(f.events).isEmpty)
            #expect(f.text(f.state) == "No")
        }
        print("Numeric argument fuzz: 96 cases, seed 0x4C494453")
    }

    @Test func generatedShellValuesRoundTripAsData() throws {
        var random = FuzzRandom(state: 0x5155_4F54_45)
        let alphabet = Array("aZ09 ' \"\\$`;()[]*?!\n\tλ🙂")
        for _ in 0..<128 {
            let count = random.index(129)
            var value = ""
            for _ in 0..<count { value.append(alphabet[random.index(alphabet.count)]) }
            let (status, output) = try ProcessIO.run(
                "/bin/bash", ["-c", "printf '%s' " + ProcessIO.shellQuote(value)])
            #expect(status == 0)
            #expect(output == value)
        }
        print("Shell quoting fuzz: 128 values, seed 0x51554F5445; OS-unrepresentable NUL excluded")
    }

    @Test func generatedLeaseAgesRespectTheFreshnessWindow() throws {
        var random = FuzzRandom(state: 0x4C45_4153_45)
        let f = try GuardFixture()
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        for _ in 0..<512 {
            let age = random.index(129) - 64
            try FileManager.default.setAttributes(
                [.modificationDate: now.addingTimeInterval(-Double(age))], ofItemAtPath: f.lease.path)
            #expect(SessionPolicy.leaseIsFresh(at: f.lease, now: now) == (-2...12).contains(age))
        }
        print("Lease fuzz: 512 ages, seed 0x4C45415345")
    }

    @Test func restorationCompletionRequiresEveryResourceToBeSettled() {
        let states: [Bool?] = [nil, false, true]
        var checks = 0
        for sleep in states {
            for lock in [false, true] {
                for display in [false, true] {
                    let complete = SessionPolicy.restorationAllowsCompletion(
                        sleepDisabled: sleep, guardLockPresent: lock, displayGuardRunning: display)
                    #expect(complete == (sleep == false && !lock && !display))
                    checks += 1
                }
            }
        }
        #expect(checks == 12)
    }
}
