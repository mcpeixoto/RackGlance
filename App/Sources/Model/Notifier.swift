import Foundation
import RackCore
@preconcurrency import UserNotifications

/// One macOS notification per alert transition. The identifier is per host and alert kind, so a
/// resolve replaces its own firing notification instead of stacking up.
@MainActor
final class Notifier {
    private var authorization: Task<Bool, Never>?

    func post(_ event: AlertEvent, hostName: String, rule: AlertRule?) {
        let content = UNMutableNotificationContent()
        content.title = Self.title(for: event, hostName: hostName, rule: rule)
        if let body = Self.body(for: event) { content.body = body }
        if event.firing {
            content.sound = .default
            content.interruptionLevel = .active
        } else {
            content.interruptionLevel = .passive
        }
        content.threadIdentifier = event.hostID.uuidString
        let request = UNNotificationRequest(identifier: Self.identifier(for: event), content: content, trigger: nil)
        let auth = authorizationTask()
        Task {
            guard await auth.value else { return }
            try? await UNUserNotificationCenter.current().add(request)
        }
    }

    /// Asked on the first alert rather than at launch: a user with no hosts never sees the prompt.
    private func authorizationTask() -> Task<Bool, Never> {
        if let authorization { return authorization }
        let task = Task<Bool, Never> {
            (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
        }
        authorization = task
        return task
    }

    static func identifier(for event: AlertEvent) -> String {
        let kind: String
        switch event.kind {
        case .metric(let ruleID, _, _, _): kind = "metric-\(ruleID.uuidString)"
        case .unreachable: kind = "unreachable"
        case .failedUnit(let unit): kind = "unit-\(unit)"
        case .containerDown(let name): kind = "container-\(name)"
        }
        return "\(event.hostID.uuidString).\(kind)"
    }

    static func title(for event: AlertEvent, hostName: String, rule: AlertRule?) -> String {
        switch event.kind {
        case .metric(_, let metric, _, let threshold):
            guard event.firing else { return "\(hostName): \(label(metric)) back to normal" }
            let direction = rule?.comparison == .below ? "below" : "above"
            var text = "\(hostName): \(label(metric)) \(direction) \(format(threshold, metric))"
            if let seconds = rule?.forSeconds, seconds > 0 { text += " for \(duration(seconds))" }
            return text
        case .unreachable:
            return event.firing ? "\(hostName): unreachable" : "\(hostName): reachable again"
        case .failedUnit(let unit):
            return event.firing ? "\(hostName): \(unit) failed" : "\(hostName): \(unit) recovered"
        case .containerDown(let name):
            return event.firing ? "\(hostName): container \(name) down" : "\(hostName): container \(name) back up"
        }
    }

    static func body(for event: AlertEvent) -> String? {
        guard event.firing, case .metric(_, let metric, let value, _) = event.kind else { return nil }
        return "Now \(format(value, metric))"
    }

    static func label(_ key: MetricKey) -> String {
        switch key {
        case .cpuPercent: "CPU"
        case .memPercent: "Memory"
        case .swapPercent: "Swap"
        case .load1: "Load (1 min)"
        case .load5: "Load (5 min)"
        case .load15: "Load (15 min)"
        case .loadPerCore: "Load per core"
        case .netRxBps: "Network in"
        case .netTxBps: "Network out"
        case .diskReadBps: "Disk read"
        case .diskWriteBps: "Disk write"
        case .diskUsedMaxPercent: "Disk"
        case .gpuPercent: "GPU"
        case .gpuMemPercent: "GPU memory"
        case .gpuTempC: "GPU temperature"
        case .runnersBusy: "Busy runners"
        case .memCacheBytes: "Memory cache"
        case .gpuMemUsedMB: "GPU memory used"
        }
    }

    static func format(_ value: Double, _ key: MetricKey) -> String {
        switch key {
        case .cpuPercent, .memPercent, .swapPercent, .diskUsedMaxPercent, .gpuPercent, .gpuMemPercent:
            return whole(value) + "%"
        case .gpuTempC:
            return whole(value) + "°C"
        case .netRxBps, .netTxBps, .diskReadBps, .diskWriteBps:
            guard value.isFinite else { return "-" }
            let bytes = Int64(exactly: value.rounded()) ?? (value < 0 ? 0 : Int64.max)
            return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .binary) + "/s"
        case .runnersBusy:
            return whole(value)
        case .memCacheBytes:
            return Formatting.memory(value)
        case .gpuMemUsedMB:
            return Formatting.memory(value * 1024 * 1024)
        case .load1, .load5, .load15, .loadPerCore:
            return value.formatted(.number.precision(.fractionLength(0...2)))
        }
    }

    /// Values come from remote hosts, so NaN or infinity must print rather than trap in Int(_:).
    private static func whole(_ value: Double) -> String {
        value.isFinite ? String(format: "%.0f", value) : "-"
    }

    static func duration(_ seconds: TimeInterval) -> String {
        if seconds >= 3600, seconds.truncatingRemainder(dividingBy: 3600) == 0 { return "\(whole(seconds / 3600)) h" }
        if seconds >= 60 { return "\(whole(seconds / 60)) min" }
        return "\(whole(seconds)) s"
    }
}
