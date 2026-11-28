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

    init(_ c: Container) {
        id = c.id; name = c.name; state = c.state; status = c.status
        cpu = c.cpuPercent.flatMap { $0.isFinite ? $0 : nil } ?? -1
        mem = c.memUsedBytes.flatMap { $0.isFinite ? $0 : nil } ?? -1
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
        VStack(alignment: .leading) {
            TextField("Filter", text: $filter)
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 240)
            if containers.isEmpty {
                Text("No containers").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Table(rows, sortOrder: $sortOrder) {
                    TableColumn("Name", value: \.name)
                    TableColumn("State", value: \.state) { row in
                        Text(row.state).foregroundStyle(row.state == "running" ? Color.primary : Color.red)
                    }
                    TableColumn("CPU", value: \.cpu) { row in
                        Text(row.cpu < 0 ? Formatting.placeholder : Formatting.percent(row.cpu)).monospacedDigit()
                    }
                    .width(60)
                    TableColumn("Memory", value: \.mem) { row in
                        Text(row.mem < 0 ? Formatting.placeholder : Formatting.bytes(row.mem)).monospacedDigit()
                    }
                    .width(80)
                    TableColumn("Status", value: \.status)
                }
            }
        }
        .padding()
    }
}
