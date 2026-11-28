import SwiftUI
import RackCore

/// Up to five alerts firing right now, newest first, in the notification wording.
struct FiringAlertsList: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let events = Array(model.firingAlerts.values.sorted { $0.timestamp > $1.timestamp }.prefix(5))
        if !events.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(events, id: \.self) { event in
                    Label(title(for: event), systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.red)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func title(for event: AlertEvent) -> String {
        let name = model.hosts.first { $0.id == event.hostID }?.name ?? "Host"
        var rule: AlertRule?
        if case .metric(let ruleID, _, _, _) = event.kind { rule = model.config.rules.first { $0.id == ruleID } }
        return Notifier.title(for: event, hostName: name, rule: rule)
    }
}
