import Foundation

public struct ThermalPowerPolicy: Equatable, Sendable {
    public enum State: Equatable, Sendable {
        case observing
        case warming(since: TimeInterval)
        case requested
    }

    public enum Action: Equatable, Sendable {
        case none
        case requestLowPower
        case endSession
    }

    public static let warmDuration: TimeInterval = 30
    public static let maximumSampleGap: TimeInterval = 2.5
    public private(set) var state: State = .observing
    private var lastSample: TimeInterval?

    public init() {}

    public mutating func observe(
        _ thermal: ProcessInfo.ThermalState, at uptime: TimeInterval
    ) -> Action {
        guard SessionPolicy.thermalAllowsSession(thermal), uptime.isFinite, uptime >= 0 else {
            return .endSession
        }
        let continuous =
            lastSample.map {
                uptime >= $0 && uptime - $0 <= Self.maximumSampleGap
            } ?? true
        lastSample = uptime
        if state == .requested { return .none }
        guard thermal == .fair else {
            state = .observing
            return .none
        }
        guard continuous, case .warming(let since) = state else {
            state = .warming(since: uptime)
            return .none
        }
        guard uptime - since >= Self.warmDuration else { return .none }
        state = .requested
        return .requestLowPower
    }
}
