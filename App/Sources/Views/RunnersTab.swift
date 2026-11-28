import SwiftUI
import RackCore

private struct RunnerRow: Identifiable {
    let runner: RunnerStatus
    var id: String { runner.name }
}

struct RunnersTab: View {
    let runners: [RunnerStatus]

    var body: some View {
        if runners.isEmpty {
            Text("No runners").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            Table(runners.sorted { $0.name < $1.name }.map(RunnerRow.init)) {
                TableColumn("Name") { row in Text(row.runner.name) }
                TableColumn("State") { row in
                    Text(row.runner.busy ? "Busy" : "Idle")
                        .foregroundStyle(row.runner.busy ? Color.orange : Color.secondary)
                }
                .width(60)
                TableColumn("Uptime") { row in
                    Text(Formatting.uptime(row.runner.uptime)).monospacedDigit()
                }
                .width(80)
            }
            .padding()
        }
    }
}
