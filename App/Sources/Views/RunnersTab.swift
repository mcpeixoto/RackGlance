import SwiftUI
import RackCore

private struct RunnerRow: Identifiable {
    let name: String
    let busy: Bool
    let uptime: TimeInterval
    var id: String { name }
    /// Sort key: busy runners first when ascending.
    var busyRank: Int { busy ? 0 : 1 }

    init(_ r: RunnerStatus) { name = r.name; busy = r.busy; uptime = r.uptime }
}

struct RunnersTab: View {
    let runners: [RunnerStatus]
    @State private var sortOrder = [KeyPathComparator(\RunnerRow.name)]

    var body: some View {
        if runners.isEmpty {
            ContentUnavailableView("No runners", systemImage: "figure.run",
                                   description: Text("No GitHub Actions runner processes found on this host."))
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Text("\(runners.filter(\.busy).count) of \(runners.count) busy")
                    .font(.callout).foregroundStyle(.secondary).monospacedDigit()
                Table(runners.map(RunnerRow.init).sorted(using: sortOrder), sortOrder: $sortOrder) {
                    TableColumn("Name", value: \.name)
                    TableColumn("State", value: \.busyRank) { row in
                        HStack(spacing: 5) {
                            Circle().fill(row.busy ? Color.orange : Color.secondary.opacity(0.5)).frame(width: 7, height: 7)
                            Text(row.busy ? "Busy" : "Idle").foregroundStyle(row.busy ? Color.primary : Color.secondary)
                        }
                    }
                    .width(70)
                    TableColumn("Uptime", value: \.uptime) { row in
                        Text(Formatting.uptime(row.uptime))
                            .monospacedDigit()
                            .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                    .width(80)
                }
            }
            .padding()
        }
    }
}
