import Foundation
import Testing

@testable import SessionCore

@Suite struct ThermalPowerTests {
    @Test func briefWarmSpikesNeverRequestLowPower() {
        var policy = ThermalPowerPolicy()
        for time in 0..<300 {
            let state: ProcessInfo.ThermalState = time % 30 == 29 ? .nominal : .fair
            #expect(policy.observe(state, at: Double(time)) == .none)
        }
        #expect(policy.state == .observing)
    }

    @Test func sustainedWarmRequestsOnceAtTheBoundary() {
        var policy = ThermalPowerPolicy()
        for time in 0..<30 {
            #expect(policy.observe(.fair, at: Double(time)) == .none)
        }
        #expect(policy.observe(.fair, at: 30) == .requestLowPower)
        #expect(policy.state == .requested)
        #expect(policy.observe(.nominal, at: 31) == .none)
        #expect(policy.state == .requested)
        #expect(policy.observe(.fair, at: 32) == .none)
    }

    @Test func missingSamplesResetWarmup() {
        var policy = ThermalPowerPolicy()
        for time in 0..<29 { _ = policy.observe(.fair, at: Double(time)) }
        #expect(policy.observe(.fair, at: 40) == .none)
        #expect(policy.state == .warming(since: 40))
        for time in 41..<70 { #expect(policy.observe(.fair, at: Double(time)) == .none) }
        #expect(policy.observe(.fair, at: 70) == .requestLowPower)
    }

    @Test(arguments: [ProcessInfo.ThermalState.serious, .critical])
    func emergencyCutoffIsImmediateEvenAfterLowPowerWasRequested(_ state: ProcessInfo.ThermalState) {
        var policy = ThermalPowerPolicy()
        #expect(policy.observe(state, at: 0) == .endSession)
        for time in 0...30 { _ = policy.observe(.fair, at: Double(time)) }
        #expect(policy.state == .requested)
        #expect(policy.observe(state, at: 31) == .endSession)
    }

    @Test func invalidClockCannotRequestLowPower() {
        for time in [Double.nan, .infinity, -.infinity, -1] {
            var policy = ThermalPowerPolicy()
            #expect(policy.observe(.fair, at: time) == .endSession)
            #expect(policy.state != .requested)
        }
    }

    @Test func backwardClockDoesNotCompleteWarmup() {
        var policy = ThermalPowerPolicy()
        for time in 100..<129 { _ = policy.observe(.fair, at: Double(time)) }
        #expect(policy.observe(.fair, at: 1) == .none)
        #expect(policy.state == .warming(since: 1))
    }

    @Test func generatedThermalHistoriesRequireContinuousWarmth() {
        for seed in 1...32 {
            var random = UInt64(seed)
            var policy = ThermalPowerPolicy()
            var now = 0.0
            var warmSince: Double?
            var requested = false
            for _ in 0..<2048 {
                random = random &* 6_364_136_223_846_793_005 &+ 1
                let gap = random % 17 == 0 ? 4.0 : 1.0
                now += gap
                let state: ProcessInfo.ThermalState = random % 7 == 0 ? .nominal : .fair
                if gap > ThermalPowerPolicy.maximumSampleGap || state != .fair { warmSince = nil }
                if state == .fair, warmSince == nil { warmSince = now }
                let action = policy.observe(state, at: now)
                if action == .requestLowPower {
                    #expect(!requested)
                    #expect(state == .fair)
                    #expect(warmSince.map { now - $0 >= 30 } == true)
                    requested = true
                }
                if requested { #expect(policy.state == .requested) }
            }
        }
    }
}
