import Foundation
import Testing
@testable import RackCore

private let t0 = Date(timeIntervalSince1970: 1_000_000)
private func at(_ s: TimeInterval) -> Date { t0.addingTimeInterval(s) }
private func sample(_ s: TimeInterval, _ values: [MetricKey: Double]) -> MetricSample { MetricSample(timestamp: at(s), values: values) }
private func running(_ name: String, status: String = "Up 1 hour") -> Container { Container(id: name, name: name, state: "running", status: status) }
private func exited(_ name: String) -> Container { Container(id: name, name: name, state: "exited", status: "Exited (1) 3 seconds ago") }

private let diskRule = AlertRule(metric: .diskUsedMaxPercent, comparison: .above, threshold: 90, forSeconds: 300)

@Test func defaultsCoverDiskLoadAndMemory() {
    let d = AlertRule.defaults
    #expect(d.count == 3)
    #expect(d.contains { $0.metric == .diskUsedMaxPercent && $0.threshold == 90 && $0.forSeconds == 300 && $0.comparison == .above })
    #expect(d.contains { $0.metric == .loadPerCore && $0.threshold == 2 && $0.forSeconds == 600 })
    #expect(d.contains { $0.metric == .memPercent && $0.threshold == 95 && $0.forSeconds == 300 })
    #expect(Set(d.map(\.id)).count == 3)
}

@Test func firesOnlyAfterConditionHeldForSeconds() {
    var e = AlertEngine(rules: [diskRule])
    let h = UUID()
    #expect(e.ingest(hostID: h, sample: sample(0, [.diskUsedMaxPercent: 95])).isEmpty)
    #expect(e.ingest(hostID: h, sample: sample(299, [.diskUsedMaxPercent: 95])).isEmpty)
    let fired = e.ingest(hostID: h, sample: sample(300, [.diskUsedMaxPercent: 96]))
    #expect(fired == [AlertEvent(hostID: h, kind: .metric(ruleID: diskRule.id, metric: .diskUsedMaxPercent, value: 96, threshold: 90), firing: true, timestamp: at(300))])
    // Exactly one event per firing.
    #expect(e.ingest(hostID: h, sample: sample(400, [.diskUsedMaxPercent: 97])).isEmpty)
    let resolved = e.ingest(hostID: h, sample: sample(500, [.diskUsedMaxPercent: 80]))
    #expect(resolved.count == 1)
    #expect(resolved.first?.firing == false)
}

@Test func dipResetsTimer() {
    var e = AlertEngine(rules: [diskRule])
    let h = UUID()
    _ = e.ingest(hostID: h, sample: sample(0, [.diskUsedMaxPercent: 95]))
    _ = e.ingest(hostID: h, sample: sample(200, [.diskUsedMaxPercent: 85]))
    #expect(e.ingest(hostID: h, sample: sample(250, [.diskUsedMaxPercent: 95])).isEmpty)
    #expect(e.ingest(hostID: h, sample: sample(500, [.diskUsedMaxPercent: 95])).isEmpty)
    #expect(e.ingest(hostID: h, sample: sample(550, [.diskUsedMaxPercent: 95])).count == 1)
}

@Test func hysteresisPreventsFlapping() {
    var e = AlertEngine(rules: [AlertRule(metric: .memPercent, comparison: .above, threshold: 90, forSeconds: 0)])
    let h = UUID()
    #expect(e.ingest(hostID: h, sample: sample(0, [.memPercent: 91])).count == 1)
    var events: [AlertEvent] = []
    for (i, v) in [89.0, 90.5, 88.0, 91.0, 85.6, 92.0].enumerated() {
        events += e.ingest(hostID: h, sample: sample(TimeInterval(i + 1), [.memPercent: v]))
    }
    #expect(events.isEmpty)
    // 5% of 90 is 4.5, so the resolve point is below 85.5.
    let resolved = e.ingest(hostID: h, sample: sample(10, [.memPercent: 85.4]))
    #expect(resolved.map(\.firing) == [false])
}

@Test func belowRuleHysteresisGoesUp() {
    var e = AlertEngine(rules: [AlertRule(metric: .cpuPercent, comparison: .below, threshold: 10, forSeconds: 0)])
    let h = UUID()
    #expect(e.ingest(hostID: h, sample: sample(0, [.cpuPercent: 5])).map(\.firing) == [true])
    #expect(e.ingest(hostID: h, sample: sample(1, [.cpuPercent: 10.4])).isEmpty)
    #expect(e.ingest(hostID: h, sample: sample(2, [.cpuPercent: 10.6])).map(\.firing) == [false])
}

@Test func hostSpecificVersusGlobalRules() {
    let a = UUID(), b = UUID()
    let onlyA = AlertRule(hostID: a, metric: .cpuPercent, comparison: .above, threshold: 50, forSeconds: 0)
    let global = AlertRule(metric: .memPercent, comparison: .above, threshold: 50, forSeconds: 0)
    var e = AlertEngine(rules: [onlyA, global])
    let ea = e.ingest(hostID: a, sample: sample(0, [.cpuPercent: 99, .memPercent: 99]))
    let eb = e.ingest(hostID: b, sample: sample(0, [.cpuPercent: 99, .memPercent: 99]))
    #expect(Set(ea.compactMap { if case .metric(let id, _, _, _) = $0.kind { id } else { nil } }) == [onlyA.id, global.id])
    #expect(eb.compactMap { if case .metric(let id, _, _, _) = $0.kind { id } else { nil } } == [global.id])
    #expect(eb.allSatisfy { $0.hostID == b })
}

@Test func disabledRuleNeverFires() {
    var e = AlertEngine(rules: [AlertRule(metric: .cpuPercent, comparison: .above, threshold: 1, forSeconds: 0, enabled: false)])
    let h = UUID()
    for s in 0..<10 { #expect(e.ingest(hostID: h, sample: sample(TimeInterval(s * 100), [.cpuPercent: 100])).isEmpty) }
}

@Test func missingMetricLeavesStateUnchanged() {
    var e = AlertEngine(rules: [diskRule])
    let h = UUID()
    _ = e.ingest(hostID: h, sample: sample(0, [.diskUsedMaxPercent: 95]))
    #expect(e.ingest(hostID: h, sample: sample(100, [.cpuPercent: 3])).isEmpty)
    // The timer from t=0 kept running through the sample without the key.
    #expect(e.ingest(hostID: h, sample: sample(300, [.diskUsedMaxPercent: 95])).count == 1)
    #expect(e.ingest(hostID: h, sample: sample(400, [:])).isEmpty)
}

@Test func unreachableFiresOnceAtThresholdAndResolvesOnUp() {
    var e = AlertEngine()
    let h = UUID()
    #expect(e.ingest(hostID: h, state: .unreachable, at: at(0)).isEmpty)
    #expect(e.ingest(hostID: h, state: .unreachable, at: at(59)).isEmpty)
    #expect(e.ingest(hostID: h, state: .unreachable, at: at(60)) == [AlertEvent(hostID: h, kind: .unreachable, firing: true, timestamp: at(60))])
    #expect(e.ingest(hostID: h, state: .unreachable, at: at(120)).isEmpty)
    #expect(e.ingest(hostID: h, state: .up, at: at(130)) == [AlertEvent(hostID: h, kind: .unreachable, firing: false, timestamp: at(130))])
    #expect(e.ingest(hostID: h, state: .up, at: at(140)).isEmpty)
}

@Test func upBeforeThresholdResetsUnreachableTimer() {
    var e = AlertEngine()
    let h = UUID()
    _ = e.ingest(hostID: h, state: .unreachable, at: at(0))
    _ = e.ingest(hostID: h, state: .up, at: at(30))
    #expect(e.ingest(hostID: h, state: .unreachable, at: at(40)).isEmpty)
    #expect(e.ingest(hostID: h, state: .unreachable, at: at(90)).isEmpty)
    #expect(e.ingest(hostID: h, state: .unreachable, at: at(100)).count == 1)
}

@Test func pausedNeverFiresAndResetsTimer() {
    var e = AlertEngine()
    let h = UUID()
    _ = e.ingest(hostID: h, state: .unreachable, at: at(0))
    #expect(e.ingest(hostID: h, state: .paused, at: at(50)).isEmpty)
    for s in stride(from: 60.0, through: 600, by: 60) { #expect(e.ingest(hostID: h, state: .paused, at: at(s)).isEmpty) }
    #expect(e.ingest(hostID: h, state: .unreachable, at: at(610)).isEmpty)
    #expect(e.ingest(hostID: h, state: .unreachable, at: at(669)).isEmpty)
    #expect(e.ingest(hostID: h, state: .unreachable, at: at(670)).count == 1)
}

@Test func failedUnitsFireAtBaselineAppearAndResolve() {
    var e = AlertEngine()
    let h = UUID()
    let first = e.ingest(hostID: h, containers: nil, failedUnits: [FailedUnit(unit: "a.service", description: "A")], at: at(0))
    #expect(first == [AlertEvent(hostID: h, kind: .failedUnit("a.service"), firing: true, timestamp: at(0))])
    #expect(e.ingest(hostID: h, containers: nil, failedUnits: [FailedUnit(unit: "a.service", description: "A")], at: at(10)).isEmpty)
    let second = e.ingest(hostID: h, containers: nil, failedUnits: [FailedUnit(unit: "b.service", description: "B")], at: at(20))
    #expect(Set(second) == [
        AlertEvent(hostID: h, kind: .failedUnit("b.service"), firing: true, timestamp: at(20)),
        AlertEvent(hostID: h, kind: .failedUnit("a.service"), firing: false, timestamp: at(20)),
    ])
    #expect(e.ingest(hostID: h, containers: nil, failedUnits: [], at: at(30)) == [AlertEvent(hostID: h, kind: .failedUnit("b.service"), firing: false, timestamp: at(30))])
}

@Test func containerRunningToExitedFires() {
    var e = AlertEngine()
    let h = UUID()
    #expect(e.ingest(hostID: h, containers: [running("web"), running("db")], failedUnits: nil, at: at(0)).isEmpty)
    #expect(e.ingest(hostID: h, containers: [exited("web"), running("db")], failedUnits: nil, at: at(30)) == [AlertEvent(hostID: h, kind: .containerDown("web"), firing: true, timestamp: at(30))])
    #expect(e.ingest(hostID: h, containers: [exited("web"), running("db")], failedUnits: nil, at: at(60)).isEmpty)
    #expect(e.ingest(hostID: h, containers: [running("web"), running("db")], failedUnits: nil, at: at(90)) == [AlertEvent(hostID: h, kind: .containerDown("web"), firing: false, timestamp: at(90))])
}

@Test func containerBecomingUnhealthyOrRestartingFires() {
    var e = AlertEngine()
    let h = UUID()
    _ = e.ingest(hostID: h, containers: [running("a"), running("b")], failedUnits: nil, at: at(0))
    let ev = e.ingest(hostID: h, containers: [running("a", status: "Up 5 minutes (unhealthy)"), Container(id: "b", name: "b", state: "restarting", status: "Restarting (1)")], failedUnits: nil, at: at(30))
    #expect(Set(ev.map(\.kind)) == [.containerDown("a"), .containerDown("b")])
    #expect(ev.allSatisfy { $0.firing })
}

@Test func containerExitedAtBaselineDoesNotFire() {
    var e = AlertEngine()
    let h = UUID()
    #expect(e.ingest(hostID: h, containers: [exited("old"), running("web")], failedUnits: nil, at: at(0)).isEmpty)
    #expect(e.ingest(hostID: h, containers: [exited("old"), running("web")], failedUnits: nil, at: at(30)).isEmpty)
    // Once it has been seen running, a later exit is a real transition.
    _ = e.ingest(hostID: h, containers: [running("old"), running("web")], failedUnits: nil, at: at(60))
    #expect(e.ingest(hostID: h, containers: [exited("old"), running("web")], failedUnits: nil, at: at(90)).map(\.kind) == [.containerDown("old")])
}

@Test func removedDownContainerResolves() {
    var e = AlertEngine()
    let h = UUID()
    _ = e.ingest(hostID: h, containers: [running("web")], failedUnits: nil, at: at(0))
    _ = e.ingest(hostID: h, containers: [exited("web")], failedUnits: nil, at: at(30))
    #expect(e.ingest(hostID: h, containers: [], failedUnits: nil, at: at(60)) == [AlertEvent(hostID: h, kind: .containerDown("web"), firing: false, timestamp: at(60))])
}

@Test func nilSectionsDoNotChangeState() {
    var e = AlertEngine()
    let h = UUID()
    _ = e.ingest(hostID: h, containers: [running("web")], failedUnits: [FailedUnit(unit: "x.service", description: "")], at: at(0))
    #expect(e.ingest(hostID: h, containers: nil, failedUnits: nil, at: at(10)).isEmpty)
    // Baseline and firing set survive the nil tick: the exit still fires, the unit is not re-fired.
    #expect(e.ingest(hostID: h, containers: [exited("web")], failedUnits: nil, at: at(20)).map(\.kind) == [.containerDown("web")])
    #expect(e.ingest(hostID: h, containers: nil, failedUnits: [FailedUnit(unit: "x.service", description: "")], at: at(30)).isEmpty)
}

@Test func nilContainersBeforeBaselineDoNotSetIt() {
    var e = AlertEngine()
    let h = UUID()
    _ = e.ingest(hostID: h, containers: nil, failedUnits: [], at: at(0))
    // The first real container list is still the baseline.
    #expect(e.ingest(hostID: h, containers: [exited("web")], failedUnits: nil, at: at(10)).isEmpty)
}

@Test func removeHostForgetsState() {
    var e = AlertEngine()
    let h = UUID()
    _ = e.ingest(hostID: h, containers: nil, failedUnits: [FailedUnit(unit: "x.service", description: "")], at: at(0))
    e.removeHost(h)
    #expect(e.ingest(hostID: h, containers: nil, failedUnits: [FailedUnit(unit: "x.service", description: "")], at: at(10)).count == 1)
}
