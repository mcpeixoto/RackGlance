import SwiftUI
import RackCore

/// One "6 alerts" row that expands into the firing alerts grouped by host, so a noisy host
/// cannot push every card off the bottom of the popover. Collapsed by default.
struct FiringAlertsList: View {
    @Environment(AppModel.self) private var model
    @State private var expanded = false

    private struct Group: Identifiable {
        let id: UUID
        let name: String
        let alerts: [(key: String, title: String)]
    }

    var body: some View {
        let groups = self.groups
        let total = groups.reduce(0) { $0 + $1.alerts.count }
        if total > 0 {
            VStack(alignment: .leading, spacing: 6) {
                Button {
                    expanded.toggle()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
                        Text(Formatting.count(total, "alert")).fontWeight(.medium).monospacedDigit()
                        Text(groups.map(\.name).joined(separator: ", "))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .rotationEffect(.degrees(expanded ? 90 : 0))
                    }
                    .font(.callout)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(expanded ? "Hide firing alerts" : "Show firing alerts")
                .accessibilityLabel("\(Formatting.count(total, "alert")) firing")
                .accessibilityValue(expanded ? "Expanded" : "Collapsed")

                if expanded {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(groups) { group in
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(group.name).font(.caption.weight(.semibold))
                                    ForEach(group.alerts, id: \.key) { alert in
                                        Text(alert.title)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                            .help(alert.title)
                                            .padding(.leading, 8)
                                    }
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 160)
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(Color.red.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
            .animation(.easeOut(duration: 0.15), value: expanded)
        }
    }

    /// Hosts in config order, alerts newest first within each host.
    private var groups: [Group] {
        let byHost = Dictionary(grouping: model.firingAlerts, by: { $0.value.hostID })
        var ordered = model.hosts.map(\.id).filter { byHost[$0] != nil }
        ordered += byHost.keys.filter { !ordered.contains($0) }
        return ordered.map { hostID in
            let name = model.hosts.first { $0.id == hostID }?.name ?? "Host"
            let alerts = (byHost[hostID] ?? [])
                .sorted { $0.value.timestamp > $1.value.timestamp }
                .map { (key: $0.key, title: title(for: $0.value, hostName: name)) }
            return Group(id: hostID, name: name, alerts: alerts)
        }
    }

    /// The notification wording without its "Host: " prefix, since the group heading names it.
    private func title(for event: AlertEvent, hostName: String) -> String {
        var rule: AlertRule?
        if case .metric(let ruleID, _, _, _) = event.kind { rule = model.config.rules.first { $0.id == ruleID } }
        let text = Notifier.title(for: event, hostName: hostName, rule: rule)
        let prefix = hostName + ": "
        return text.hasPrefix(prefix) ? String(text.dropFirst(prefix.count)) : text
    }
}
