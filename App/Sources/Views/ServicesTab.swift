import SwiftUI
import RackCore

struct ServicesTab: View {
    let failedUnits: [FailedUnit]

    var body: some View {
        if failedUnits.isEmpty {
            ContentUnavailableView {
                Label("No failed units", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            } description: {
                Text("systemd reports every unit as healthy.")
            }
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Text(failedUnits.count == 1 ? "1 failed unit" : "\(failedUnits.count) failed units")
                    .font(.callout).foregroundStyle(.secondary)
                List(failedUnits.sorted { $0.unit < $1.unit }, id: \.unit) { unit in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: "xmark.octagon.fill").foregroundStyle(.red)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(unit.unit).font(.body.monospaced()).textSelection(.enabled)
                            if !unit.description.isEmpty {
                                Text(unit.description).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
            .padding()
        }
    }
}
