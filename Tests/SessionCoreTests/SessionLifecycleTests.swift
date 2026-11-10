import Foundation
import Testing

@testable import SessionCore

// Evaluate mutating transitions before the testing macros capture values.
private func expect(_ condition: Bool, sourceLocation: SourceLocation = #_sourceLocation) {
    #expect(condition, sourceLocation: sourceLocation)
}

private func requireID(_ value: UUID?, sourceLocation: SourceLocation = #_sourceLocation) throws -> UUID {
    try #require(value, sourceLocation: sourceLocation)
}

private enum Scenario: CaseIterable {
    case idle, authorizing, verifying, active, ending, recoveryRequired, recovering
}

private func lifecycle(in scenario: Scenario) throws -> SessionLifecycle {
    if scenario == .idle { return SessionLifecycle() }
    if scenario == .recoveryRequired { return SessionLifecycle(recoveryRequired: true) }
    if scenario == .recovering {
        var value = SessionLifecycle(recoveryRequired: true)
        _ = try requireID(value.recover())
        return value
    }
    var value = SessionLifecycle()
    let operation = try requireID(value.start())
    if scenario == .authorizing { return value }
    expect(value.authorizationSucceeded(for: operation))
    if scenario == .verifying { return value }
    expect(value.activate(for: operation))
    if scenario == .active { return value }
    expect(value.end())
    return value
}

@Test(arguments: Scenario.allCases)
private func startsAndRecoveryRespectEveryState(_ scenario: Scenario) throws {
    let initial = try lifecycle(in: scenario)
    var starting = initial
    expect((starting.start() != nil) == (scenario == .idle))
    if scenario != .idle { expect(starting.phase == initial.phase) }
    var recovering = initial
    expect((recovering.recover() != nil) == (scenario == .recoveryRequired))
    if scenario != .recoveryRequired { expect(recovering.phase == initial.phase) }
}

@Test(arguments: Scenario.allCases)
private func authorizationAndActivationRequireTheirOwnState(_ scenario: Scenario) throws {
    let initial = try lifecycle(in: scenario)
    let operation = initial.phase.operationID ?? UUID()
    var authorizing = initial
    expect(authorizing.authorizationSucceeded(for: operation) == (scenario == .authorizing))
    if scenario != .authorizing { expect(authorizing.phase == initial.phase) }
    var activating = initial
    expect(activating.activate(for: operation) == (scenario == .verifying))
    if scenario != .verifying { expect(activating.phase == initial.phase) }
}

@Test(arguments: Scenario.allCases)
private func endingAndRestorationRequireTheirOwnState(_ scenario: Scenario) throws {
    let initial = try lifecycle(in: scenario)
    let operation = initial.phase.operationID ?? UUID()
    var ending = initial
    let canEnd = [.authorizing, .verifying, .active].contains(scenario)
    expect(ending.end() == canEnd)
    if !canEnd { expect(ending.phase == initial.phase) }
    var completing = initial
    expect(completing.finishEnding(for: operation, restored: true) == (scenario == .ending))
    if scenario == .ending {
        expect(completing.phase == .idle)
    } else {
        expect(completing.phase == initial.phase)
    }
    var recovering = initial
    expect(recovering.finishRecovery(for: operation, restored: true) == (scenario == .recovering))
    if scenario == .recovering {
        expect(recovering.phase == .idle)
    } else {
        expect(recovering.phase == initial.phase)
    }
}

@Test(arguments: Scenario.allCases)
private func foreignOperationCompletionsAreIgnored(_ scenario: Scenario) throws {
    var value = try lifecycle(in: scenario)
    let before = value.phase
    let foreign = UUID()
    expect(!value.authorizationSucceeded(for: foreign))
    expect(!value.activate(for: foreign))
    expect(!value.finishEnding(for: foreign, restored: true))
    expect(!value.finishRecovery(for: foreign, restored: true))
    expect(value.phase == before)
}

@Test private func cancelledAuthorizationCannotAffectTheNextSession() throws {
    var value = SessionLifecycle()
    let old = try requireID(value.start())
    expect(value.end())
    expect(value.finishEnding(for: old, restored: true))
    let current = try requireID(value.start())
    expect(!value.authorizationSucceeded(for: old))
    expect(value.phase == .authorizing(current))
    expect(value.authorizationSucceeded(for: current))
    expect(value.activate(for: current))
    expect(value.isActive)
}

@Test private func failedRestorationRequiresExplicitRecovery() throws {
    var value = try lifecycle(in: .active)
    let operation = try requireID(value.phase.operationID)
    expect(value.end())
    expect(value.finishEnding(for: operation, restored: false))
    expect(value.needsRecovery)
    expect(value.start() == nil)
    let first = try requireID(value.recover())
    expect(value.finishRecovery(for: first, restored: false))
    expect(value.needsRecovery)
    let second = try requireID(value.recover())
    expect(!value.finishRecovery(for: first, restored: true))
    expect(value.phase == .recovering(second))
    expect(value.finishRecovery(for: second, restored: true))
    expect(value.phase == .idle)
    expect(!value.needsRecovery)
    expect(value.start() != nil)
}

@Test private func duplicateAuthorizationCannotReactivateASession() throws {
    var value = SessionLifecycle()
    let operation = try requireID(value.start())
    expect(value.authorizationSucceeded(for: operation))
    expect(!value.authorizationSucceeded(for: operation))
    expect(value.activate(for: operation))
    expect(!value.activate(for: operation))
    expect(!value.authorizationSucceeded(for: operation))
    expect(value.phase == .active(operation))
}

@Test(arguments: Scenario.allCases)
private func recoveryDetectionCannotReplaceARunningOperation(_ scenario: Scenario) throws {
    var value = try lifecycle(in: scenario)
    let before = value.phase
    value.requireRecovery()
    expect(value.phase == (scenario == .idle ? .recoveryRequired : before))
}

@Test(arguments: Scenario.allCases)
private func authorizationLaunchRequiresCurrentUncancelledIntent(_ scenario: Scenario) throws {
    let value = try lifecycle(in: scenario)
    let operation = value.phase.operationID ?? UUID()
    let eligible = [.authorizing, .recovering].contains(scenario)
    #expect(value.allowsAuthorization(for: operation, terminationRequested: false) == eligible)
    #expect(!value.allowsAuthorization(for: operation, terminationRequested: true))
    #expect(!value.allowsAuthorization(for: UUID(), terminationRequested: false))
}

@MainActor
@Test private func queuedAuthorizationChecksIntentBeforeCallingItsProvider() async throws {
    var value = SessionLifecycle()
    let result = value.start()
    let operation = try #require(result)
    var calls = 0
    let cancelled = Task { @MainActor in
        if value.allowsAuthorization(for: operation, terminationRequested: false) { calls += 1 }
    }
    _ = value.end()
    await cancelled.value
    #expect(calls == 0)

    var live = SessionLifecycle()
    let nextResult = live.start()
    let next = try #require(nextResult)
    let approved = Task { @MainActor in
        if live.allowsAuthorization(for: next, terminationRequested: false) { calls += 1 }
    }
    await approved.value
    #expect(calls == 1)
}
