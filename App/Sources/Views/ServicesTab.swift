import SwiftUI
import RackCore

struct ServicesTab: View {
    let failedUnits: [FailedUnit]

    var body: some View {
        if failedUnits.isEmpty {
            Label("All good", systemImage: "checkmark.circle")
                .foregroundStyle(.green)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List(failedUnits, id: \.unit) { unit in
                VStack(alignment: .leading) {
                    Label(unit.unit, systemImage: "xmark.octagon.fill").foregroundStyle(.red)
                    if !unit.description.isEmpty {
                        Text(unit.description).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}
