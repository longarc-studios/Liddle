import Foundation

public enum SessionPhase: Equatable, Sendable {
    case idle
    case authorizing(UUID)
    case verifying(UUID)
    case active(UUID)
    case ending(UUID)
    case recoveryRequired
    case recovering(UUID)

    public var title: String {
        switch self {
        case .idle: return "Ready"
        case .recoveryRequired: return "Recovery"
        case .authorizing, .verifying: return "Starting"
        case .active: return "On"
        case .ending: return "Ending"
        case .recovering: return "Restoring"
        }
    }

    public var operationID: UUID? {
        switch self {
        case .authorizing(let id), .verifying(let id), .active(let id), .ending(let id), .recovering(let id):
            return id
        case .idle, .recoveryRequired: return nil
        }
    }
}

public struct SessionLifecycle: Sendable {
    public private(set) var phase: SessionPhase

    public init(recoveryRequired: Bool = false) {
        phase = recoveryRequired ? .recoveryRequired : .idle
    }

    public var isActive: Bool {
        if case .active = phase { return true }
        return false
    }

    public var isBusy: Bool {
        switch phase {
        case .authorizing, .verifying, .ending, .recovering: return true
        case .idle, .active, .recoveryRequired: return false
        }
    }

    public var needsRecovery: Bool {
        switch phase {
        case .recoveryRequired, .recovering: return true
        default: return false
        }
    }

    public var isMonitoringSession: Bool {
        switch phase {
        case .authorizing, .verifying, .active: return true
        default: return false
        }
    }

    public var hasAuthorization: Bool {
        switch phase {
        case .verifying, .active: return true
        default: return false
        }
    }

    public func allowsAuthorization(for id: UUID, terminationRequested: Bool) -> Bool {
        guard !terminationRequested else { return false }
        switch phase {
        case .authorizing(let current), .recovering(let current): return current == id
        default: return false
        }
    }

    public mutating func start() -> UUID? {
        guard phase == .idle else { return nil }
        let id = UUID()
        phase = .authorizing(id)
        return id
    }

    @discardableResult
    public mutating func authorizationSucceeded(for id: UUID) -> Bool {
        guard phase == .authorizing(id) else { return false }
        phase = .verifying(id)
        return true
    }

    @discardableResult
    public mutating func activate(for id: UUID) -> Bool {
        guard phase == .verifying(id) else { return false }
        phase = .active(id)
        return true
    }

    @discardableResult
    public mutating func end() -> Bool {
        guard isMonitoringSession, let id = phase.operationID else { return false }
        phase = .ending(id)
        return true
    }

    @discardableResult
    public mutating func finishEnding(for id: UUID, restored: Bool) -> Bool {
        guard phase == .ending(id) else { return false }
        phase = restored ? .idle : .recoveryRequired
        return true
    }

    public mutating func recover() -> UUID? {
        guard phase == .recoveryRequired else { return nil }
        let id = UUID()
        phase = .recovering(id)
        return id
    }

    @discardableResult
    public mutating func finishRecovery(for id: UUID, restored: Bool) -> Bool {
        guard phase == .recovering(id) else { return false }
        phase = restored ? .idle : .recoveryRequired
        return true
    }

    public mutating func requireRecovery() {
        guard phase == .idle else { return }
        phase = .recoveryRequired
    }
}
