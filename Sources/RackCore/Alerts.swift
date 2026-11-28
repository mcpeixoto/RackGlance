import Foundation

public enum Comparison: String, Codable, Sendable { case above, below }

public struct AlertRule: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var hostID: UUID?          // nil = every host
    public var metric: MetricKey
    public var comparison: Comparison
    public var threshold: Double
    public var forSeconds: TimeInterval   // condition must hold continuously this long
    public var enabled: Bool

    public init(id: UUID = UUID(), hostID: UUID? = nil, metric: MetricKey, comparison: Comparison, threshold: Double, forSeconds: TimeInterval, enabled: Bool = true) {
        self.id = id; self.hostID = hostID; self.metric = metric; self.comparison = comparison
        self.threshold = threshold; self.forSeconds = forSeconds; self.enabled = enabled
    }

    /// disk > 90% for 5 min, loadPerCore > 2 for 10 min, memPercent > 95 for 5 min
    public static let defaults: [AlertRule] = [
        // Fixed IDs so persisted settings and in-flight alert state keep matching the defaults across launches.
        AlertRule(id: fixedID("6A1B0001-0000-4000-8000-000000000001"), metric: .diskUsedMaxPercent, comparison: .above, threshold: 90, forSeconds: 300),
        AlertRule(id: fixedID("6A1B0001-0000-4000-8000-000000000002"), metric: .loadPerCore, comparison: .above, threshold: 2, forSeconds: 600),
        AlertRule(id: fixedID("6A1B0001-0000-4000-8000-000000000003"), metric: .memPercent, comparison: .above, threshold: 95, forSeconds: 300),
    ]

    private static func fixedID(_ s: String) -> UUID { UUID(uuidString: s) ?? UUID() }

    func applies(to hostID: UUID) -> Bool { self.hostID == nil || self.hostID == hostID }

    func breached(_ value: Double) -> Bool {
        switch comparison {
        case .above: value > threshold
        case .below: value < threshold
        }
    }

    /// The resolve point sits 5% of the threshold on the safe side so a value hovering at the line cannot flap.
    func recovered(_ value: Double) -> Bool {
        let margin = abs(threshold) * 0.05
        switch comparison {
        case .above: return value < threshold - margin
        case .below: return value > threshold + margin
        }
    }
}

public enum AlertKind: Hashable, Sendable {
    case metric(ruleID: UUID, metric: MetricKey, value: Double, threshold: Double)
    case unreachable
    case failedUnit(String)
    case containerDown(String)      // container name that went from running to exited/dead or became unhealthy/restarting
}

public struct AlertEvent: Hashable, Sendable {
    public var hostID: UUID
    public var kind: AlertKind
    public var firing: Bool          // true = started, false = resolved
    public var timestamp: Date
    public init(hostID: UUID, kind: AlertKind, firing: Bool, timestamp: Date) {
        self.hostID = hostID; self.kind = kind; self.firing = firing; self.timestamp = timestamp
    }
}

public struct AlertEngine: Sendable {
    public var rules: [AlertRule]
    public var unreachableAfter: TimeInterval   // default 60

    private struct RuleState: Sendable {
        var breachSince: Date?
        var firing = false
    }

    private struct HostAlertState: Sendable {
        var rules: [UUID: RuleState] = [:]
        var unreachableSince: Date?
        var unreachableFiring = false
        /// nil until the first sampled tick, which only establishes the baseline.
        var containers: [String: Container]?
        var downContainers: Set<String> = []
        var failedUnits: Set<String> = []
    }

    private var hosts: [UUID: HostAlertState] = [:]

    /// Hysteresis: a firing metric alert resolves only when the value is past threshold by 5% of threshold in the safe direction.
    public init(rules: [AlertRule] = AlertRule.defaults, unreachableAfter: TimeInterval = 60) {
        self.rules = rules
        self.unreachableAfter = unreachableAfter
    }

    public mutating func ingest(hostID: UUID, sample: MetricSample) -> [AlertEvent] {
        var state = hosts[hostID] ?? HostAlertState()
        var events: [AlertEvent] = []
        let ts = sample.timestamp
        for rule in rules where rule.applies(to: hostID) {
            guard rule.enabled else {
                // A rule switched off must not resume a half-elapsed timer when switched back on.
                state.rules[rule.id] = nil
                continue
            }
            guard let value = sample.values[rule.metric], value.isFinite else { continue }
            var rs = state.rules[rule.id] ?? RuleState()
            let kind = AlertKind.metric(ruleID: rule.id, metric: rule.metric, value: value, threshold: rule.threshold)
            if rs.firing {
                if rule.recovered(value) {
                    rs = RuleState()
                    events.append(AlertEvent(hostID: hostID, kind: kind, firing: false, timestamp: ts))
                }
            } else if rule.breached(value) {
                let since = rs.breachSince ?? ts
                rs.breachSince = since
                if ts.timeIntervalSince(since) >= rule.forSeconds {
                    rs.firing = true
                    events.append(AlertEvent(hostID: hostID, kind: kind, firing: true, timestamp: ts))
                }
            } else {
                rs.breachSince = nil
            }
            state.rules[rule.id] = rs
        }
        hosts[hostID] = state
        return events
    }

    /// containers/failedUnits nil means "not sampled this tick" → no change. First observation of a host only sets the baseline: units already failed at first sight DO fire once (they are a real problem); containers already exited at first sight do NOT fire.
    public mutating func ingest(hostID: UUID, containers: [Container]?, failedUnits: [FailedUnit]?, at: Date) -> [AlertEvent] {
        var state = hosts[hostID] ?? HostAlertState()
        var events: [AlertEvent] = []

        if let units = failedUnits {
            let current = Set(units.map(\.unit))
            for unit in current.subtracting(state.failedUnits).sorted() {
                events.append(AlertEvent(hostID: hostID, kind: .failedUnit(unit), firing: true, timestamp: at))
            }
            for unit in state.failedUnits.subtracting(current).sorted() {
                events.append(AlertEvent(hostID: hostID, kind: .failedUnit(unit), firing: false, timestamp: at))
            }
            state.failedUnits = current
        }

        if let list = containers {
            var current: [String: Container] = [:]
            for c in list { current[c.name] = c }
            if let previous = state.containers {
                for name in current.keys.sorted() {
                    guard let now = current[name] else { continue }
                    if state.downContainers.contains(name) {
                        if Self.isHealthyRunning(now) {
                            state.downContainers.remove(name)
                            events.append(AlertEvent(hostID: hostID, kind: .containerDown(name), firing: false, timestamp: at))
                        }
                    } else if let before = previous[name], Self.isHealthyRunning(before), Self.isDown(now) {
                        state.downContainers.insert(name)
                        events.append(AlertEvent(hostID: hostID, kind: .containerDown(name), firing: true, timestamp: at))
                    }
                }
                // A removed container cannot come back up, so its alert would otherwise stay open forever.
                for name in state.downContainers.subtracting(current.keys).sorted() {
                    state.downContainers.remove(name)
                    events.append(AlertEvent(hostID: hostID, kind: .containerDown(name), firing: false, timestamp: at))
                }
            }
            state.containers = current
        }

        hosts[hostID] = state
        return events
    }

    /// unreachable continuously >= unreachableAfter fires once; .up resolves; .paused resets timers without firing
    public mutating func ingest(hostID: UUID, state hostState: HostState, at: Date) -> [AlertEvent] {
        var state = hosts[hostID] ?? HostAlertState()
        var events: [AlertEvent] = []
        switch hostState {
        case .unreachable:
            let since = state.unreachableSince ?? at
            state.unreachableSince = since
            if !state.unreachableFiring && at.timeIntervalSince(since) >= unreachableAfter {
                state.unreachableFiring = true
                events.append(AlertEvent(hostID: hostID, kind: .unreachable, firing: true, timestamp: at))
            }
        case .up, .paused:
            // Pausing closes an open alert too: nobody is watching the host, so a stale "unreachable" would linger.
            if state.unreachableFiring {
                events.append(AlertEvent(hostID: hostID, kind: .unreachable, firing: false, timestamp: at))
            }
            state.unreachableSince = nil
            state.unreachableFiring = false
            if hostState == .paused {
                for key in state.rules.keys { state.rules[key]?.breachSince = nil }
            }
        case .connecting:
            // Reconnect attempts happen while unreachable; they must not restart the outage clock.
            break
        }
        hosts[hostID] = state
        return events
    }

    public mutating func removeHost(_ hostID: UUID) {
        hosts[hostID] = nil
    }

    private static func isHealthyRunning(_ c: Container) -> Bool { c.state == "running" && !c.isUnhealthy }
    private static func isDown(_ c: Container) -> Bool { c.state == "exited" || c.state == "dead" || c.isUnhealthy }
}
