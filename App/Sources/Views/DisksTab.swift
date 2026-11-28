import SwiftUI
import RackCore

private struct DiskRow: Identifiable {
    let mount: String
    let device: String
    let size: Double
    let used: Double
    let free: Double
    let percent: Double
    var id: String { mount }

    init(_ fs: Filesystem) {
        mount = fs.mount; device = fs.device
        size = Double(fs.sizeKB) * 1024; used = Double(fs.usedKB) * 1024; free = Double(fs.availableKB) * 1024
        percent = fs.usedFraction * 100
    }
}

struct DisksTab: View {
    let filesystems: [Filesystem]
    @State private var sortOrder = [KeyPathComparator(\DiskRow.mount)]

    var body: some View {
        if filesystems.isEmpty {
            ContentUnavailableView("No filesystems", systemImage: "internaldrive",
                                   description: Text("The host has not reported any mounted filesystems yet."))
        } else {
            Table(filesystems.map(DiskRow.init).sorted(using: sortOrder), sortOrder: $sortOrder) {
                TableColumn("Mount", value: \.mount) { row in Text(row.mount).fontWeight(.medium) }
                TableColumn("Device", value: \.device) { row in Text(row.device).foregroundStyle(.secondary) }
                TableColumn("Size", value: \.size) { row in bytes(row.size) }.width(70)
                TableColumn("Used", value: \.used) { row in bytes(row.used) }.width(70)
                TableColumn("Free", value: \.free) { row in bytes(row.free) }.width(70)
                TableColumn("Use", value: \.percent) { row in UsageBar(percent: row.percent) }
                    .width(min: 120, ideal: 160)
            }
            .padding()
        }
    }

    private func bytes(_ value: Double) -> some View {
        Text(Formatting.bytes(value)).monospacedDigit().frame(maxWidth: .infinity, alignment: .trailing)
    }
}

/// Same thresholds as the host card bars: orange from 75%, red from 90%.
private struct UsageBar: View {
    let percent: Double

    var body: some View {
        HStack(spacing: 6) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(.quaternary)
                    Capsule().fill(tint).frame(width: geo.size.width * clamped / 100)
                }
            }
            .frame(height: 5)
            Text(Formatting.percent(percent)).monospacedDigit().frame(width: 36, alignment: .trailing)
        }
    }

    private var clamped: Double { percent.isFinite ? min(max(percent, 0), 100) : 0 }

    private var tint: Color {
        switch clamped {
        case 90...: .red
        case 75..<90: .orange
        default: .green
        }
    }
}
