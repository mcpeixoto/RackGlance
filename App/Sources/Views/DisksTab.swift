import SwiftUI
import RackCore

struct DisksTab: View {
    let filesystems: [Filesystem]

    var body: some View {
        if filesystems.isEmpty {
            Text("No filesystems").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List(filesystems.sorted { $0.mount < $1.mount }, id: \.mount) { fs in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(fs.mount).font(.headline)
                        Text(fs.device).font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Text("\(Formatting.bytes(Double(fs.usedKB) * 1024)) of \(Formatting.bytes(Double(fs.sizeKB) * 1024))")
                            .font(.caption)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    MetricBar(title: "Used", percent: fs.usedFraction * 100)
                }
                .padding(.vertical, 2)
            }
        }
    }
}
