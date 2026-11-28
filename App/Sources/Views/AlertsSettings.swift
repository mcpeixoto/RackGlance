import SwiftUI
import RackCore

struct AlertsSettings: View {
    @Environment(AppModel.self) private var model

    private var rules: Binding<[AlertRule]> {
        Binding(get: { model.config.rules }, set: { model.setRules($0) })
    }

    var body: some View {
        VStack(alignment: .leading) {
            List {
                ForEach(rules) { $rule in
                    AlertRuleRow(rule: $rule, hosts: model.hosts)
                        .contextMenu {
                            Button("Remove", role: .destructive) { remove(rule.id) }
                        }
                }
            }
            .listStyle(.bordered)
            HStack {
                Button { add() } label: { Image(systemName: "plus") }
                    .help("Add rule")
                Spacer()
                Text("Unreachable hosts, failed units and stopped containers always alert.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding()
    }

    private func add() {
        model.setRules(model.config.rules + [AlertRule(metric: .cpuPercent, comparison: .above, threshold: 90, forSeconds: 300)])
    }

    private func remove(_ id: UUID) {
        model.setRules(model.config.rules.filter { $0.id != id })
    }
}
