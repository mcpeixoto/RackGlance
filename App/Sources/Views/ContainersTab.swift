import SwiftUI
import RackCore

/// Table rows need non-optional sort keys; -1 stands for "not reported" and sorts last ascending-first.
private struct ContainerRow: Identifiable {
    let id: String
    let name: String
    let state: String
    let cpu: Double
    let mem: Double
    let status: String
    let unhealthy: Bool

    init(_ c: Container) {
        id = c.id; name = c.name; state = c.state; status = c.status; unhealthy = c.isUnhealthy
        cpu = c.cpuPercent.flatMap { $0.isFinite ? $0 : nil } ?? -1
        mem = c.memUsedBytes.flatMap { $0.isFinite ? $0 : nil } ?? -1
    }

    var stateColor: Color {
        if unhealthy { return .orange }
        return state == "running" ? .green : .red
    }
}

struct ContainersTab: View {
    let containers: [Container]
    @State private var filter = ""
    @State private var sortOrder = [KeyPathComparator(\ContainerRow.name)]

    private var rows: [ContainerRow] {
        let needle = filter.trimmingCharacters(in: .whitespaces)
        return containers.map(ContainerRow.init)
            .filter { needle.isEmpty || $0.name.localizedCaseInsensitiveContains(needle) }
            .sorted(using: sortOrder)
    }

    var body: some View {
        if containers.isEmpty {
            // The collector omits the docker section when docker is missing or not reachable,
            // which the app cannot tell apart from a host with no containers.
            ContentUnavailableView("No containers", systemImage: "shippingbox",
                                   description: Text("Docker is not available on this host, or it has no containers."))
        } else {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    TextField("Filter by name", text: $filter)
                        .textFieldStyle(.roundedBorder)
                        .frame(maxWidth: 240)
                    Spacer()
                    Text(summary).font(.callout).foregroundStyle(.secondary).monospacedDigit()
                }
                Table(rows, sortOrder: $sortOrder) {
                    TableColumn("Name", value: \.name)
                    TableColumn("State", value: \.state) { row in
                        HStack(spacing: 5) {
                            Circle().fill(row.stateColor).frame(width: 7, height: 7)
                            Text(row.state)
                        }
                    }
                    .width(min: 70, ideal: 90)
                    TableColumn("CPU", value: \.cpu) { row in
                        Text(row.cpu < 0 ? Formatting.placeholder : Formatting.percent(row.cpu))
                            .monospacedDigit()
                            .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                    .width(60)
                    TableColumn("Memory", value: \.mem) { row in
                        Text(row.mem < 0 ? Formatting.placeholder : Formatting.bytes(row.mem))
                            .monospacedDigit()
                            .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                    .width(80)
                    TableColumn("Status", value: \.status) { row in
                        Text(row.status).foregroundStyle(row.unhealthy ? Color.orange : Color.secondary)
                    }
                }
                if rows.isEmpty {
                    Text("No container matches \u{201C}\(filter)\u{201D}").font(.callout).foregroundStyle(.secondary)
                }
            }
            .padding()
        }
    }

    private var summary: String {
        let running = containers.filter { $0.state == "running" }.count
        return "\(running) of \(containers.count) running"
    }
}
