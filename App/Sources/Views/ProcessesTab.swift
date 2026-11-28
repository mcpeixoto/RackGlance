import SwiftUI
import RackCore

private struct MemoryRow: Identifiable {
    let pid: Int
    let name: String
    let count: Int
    let bytes: Double
    let percent: Double
    var id: String { name }

    init(_ p: TopProcess, totalBytes: Double?) {
        pid = p.pid; name = p.name; count = p.count; bytes = p.rssBytes
        percent = totalBytes.map { $0 > 0 ? 100 * p.rssBytes / $0 : 0 } ?? 0
    }
}

/// Name plus "×N" when several processes share it. Separate views keep the Table builder small
/// enough for older Swift type-checkers (Xcode 16 timed out on the inline version).
private struct ProcessNameCell: View {
    let row: MemoryRow
    var body: some View {
        HStack(spacing: 6) {
            Text(row.name).fontWeight(.medium).textSelection(.enabled)
            if row.count > 1 {
                Text("×\(row.count)").monospacedDigit().foregroundStyle(.secondary)
                    .help("\(row.count) processes named \(row.name); memory is their total")
            }
        }
    }
}

private struct ProcessPIDCell: View {
    let row: MemoryRow
    var body: some View {
        let label = row.count > 1 ? "\(row.count) procs" : String(row.pid)
        Text(label).monospacedDigit().foregroundStyle(.secondary)
            .help(row.count > 1 ? "Largest: PID \(row.pid)" : "")
    }
}

private struct GPUMemoryRow: Identifiable {
    let gpu: String
    let pid: Int
    let name: String
    let megabytes: Double
    var id: String { "\(gpu)#\(pid)" }

    init(_ p: GPUProcess, gpus: [GPUStat]) {
        let card = gpus.first { $0.uuid == p.gpuUUID }
        gpu = card.map { gpus.count > 1 ? "\($0.index): \($0.shortName)" : $0.shortName } ?? "-"
        pid = p.pid; name = p.name; megabytes = p.usedMemoryMB ?? -1
    }
}

/// Memory breakdown and the processes holding the most RAM and VRAM, from the last slow tick.
struct ProcessesTab: View {
    let topMemory: [TopProcess]
    let gpuProcesses: [GPUProcess]
    let gpus: [GPUStat]
    let mem: MemInfo?
    let receivedAt: Date?
    @State private var memoryOrder = [KeyPathComparator(\MemoryRow.bytes, order: .reverse)]
    @State private var gpuOrder = [KeyPathComparator(\GPUMemoryRow.megabytes, order: .reverse)]

    var body: some View {
        if receivedAt == nil {
            ContentUnavailableView("No process list yet", systemImage: "list.bullet.rectangle",
                                   description: Text("Processes are sampled with Docker and systemd, every few ticks."))
        } else {
            VStack(alignment: .leading, spacing: 14) {
                if let mem { MemorySummary(mem: mem) }
                section("Largest processes by memory", trailing: receivedAt.map { "Sampled \(Formatting.relative($0))" }) {
                    Table(topMemory.map { MemoryRow($0, totalBytes: mem?.totalBytes) }.sorted(using: memoryOrder),
                          sortOrder: $memoryOrder) {
                        TableColumn("Process", value: \.name) { row in ProcessNameCell(row: row) }
                        TableColumn("PID", value: \.pid) { row in ProcessPIDCell(row: row) }
                            .width(70)
                        TableColumn("Memory", value: \.bytes) { row in
                            Text(Formatting.memory(row.bytes)).monospacedDigit().frame(maxWidth: .infinity, alignment: .trailing)
                        }
                        .width(80)
                        TableColumn("Of RAM", value: \.percent) { row in ShareBar(percent: row.percent) }
                            .width(min: 120, ideal: 160)
                    }
                }
                .frame(height: Self.tableHeight(rows: topMemory.count))
                if !gpus.isEmpty { gpuSection }
                Spacer(minLength: 0)
            }
            .padding()
        }
    }

    @ViewBuilder
    private var gpuSection: some View {
        if gpuProcesses.isEmpty {
            section("GPU memory by process") {
                Text("No process holds GPU memory, or the driver does not report it per process.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
        } else {
            section("GPU memory by process") {
                Table(gpuProcesses.map { GPUMemoryRow($0, gpus: gpus) }.sorted(using: gpuOrder), sortOrder: $gpuOrder) {
                    TableColumn("Process", value: \.name) { row in Text(row.name).fontWeight(.medium).textSelection(.enabled) }
                    TableColumn("PID", value: \.pid) { row in Text(String(row.pid)).monospacedDigit().foregroundStyle(.secondary) }
                        .width(70)
                    TableColumn("GPU", value: \.gpu) { row in Text(row.gpu).foregroundStyle(.secondary) }
                        .width(min: 90, ideal: 120)
                    TableColumn("VRAM", value: \.megabytes) { row in
                        Text(row.megabytes >= 0 ? Formatting.memory(row.megabytes * 1_048_576) : Formatting.placeholder)
                            .monospacedDigit().frame(maxWidth: .infinity, alignment: .trailing)
                    }
                    .width(80)
                }
            }
            .frame(height: Self.tableHeight(rows: gpuProcesses.count))
        }
    }

    /// The lists are short (eight rows at most for memory), so each table is as tall as its rows
    /// instead of padding the tab with empty stripes. Title, header and rows of 24 pt.
    private static func tableHeight(rows: Int) -> CGFloat {
        // Typed steps: the one-line integer literal sum timed out Xcode 16's type-checker.
        let chrome: CGFloat = 28 + 30 + 6
        let rowHeight: CGFloat = 24
        return chrome + rowHeight * CGFloat(max(rows, 1))
    }

    private func section<Content: View>(_ title: String, trailing: String? = nil,
                                        @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.headline)
                Spacer()
                if let trailing { Text(trailing).font(.caption).foregroundStyle(.secondary) }
            }
            content()
        }
    }
}

/// Used, cache and free as one stacked bar, like `free` splits them.
private struct MemorySummary: View {
    let mem: MemInfo

    var body: some View {
        let total = mem.totalBytes
        let used = mem.usedBytes
        let cache = min(mem.cacheBytes ?? 0, max(0, total - used))
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text("Memory").font(.headline)
                Text(Formatting.memoryPair(used: used, total: total)).monospacedDigit().foregroundStyle(.secondary)
                Spacer()
            }
            GeometryReader { geo in
                HStack(spacing: 0) {
                    Rectangle().fill(UsageLevel(percent: total > 0 ? 100 * used / total : 0).color)
                        .frame(width: total > 0 ? geo.size.width * used / total : 0)
                    Rectangle().fill(Color.mint.opacity(0.45))
                        .frame(width: total > 0 ? geo.size.width * cache / total : 0)
                    Rectangle().fill(.quaternary)
                }
                .clipShape(Capsule())
            }
            .frame(height: 8)
            HStack(spacing: 16) {
                legend(UsageLevel(percent: total > 0 ? 100 * used / total : 0).color, "Used", used)
                if mem.cacheBytes != nil { legend(.mint.opacity(0.45), "Cache", cache) }
                legend(Color.secondary.opacity(0.3), "Free", max(0, total - used - cache))
                HStack(spacing: 4) {
                    Text("Available").foregroundStyle(.secondary)
                    Text(Formatting.memory(mem.availableBytes)).monospacedDigit()
                }
                .help("Free plus the cache the kernel can reclaim")
                if mem.swapTotalKB > 0 {
                    HStack(spacing: 4) {
                        Text("Swap").foregroundStyle(.secondary)
                        Text(Formatting.memoryPair(used: mem.swapUsedBytes, total: mem.swapTotalBytes)).monospacedDigit()
                    }
                }
            }
            .font(.caption)
        }
        .help("Used is what applications hold; cache is file data the kernel frees on demand.")
    }

    private func legend(_ color: Color, _ title: String, _ bytes: Double) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(title).foregroundStyle(.secondary)
            Text(Formatting.memory(bytes)).monospacedDigit()
        }
    }
}

/// A process's share of RAM; mostly small, so it uses one calm tint rather than the alert bands.
private struct ShareBar: View {
    let percent: Double

    var body: some View {
        HStack(spacing: 6) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(.quaternary)
                    Capsule().fill(Color.accentColor.opacity(0.8)).frame(width: geo.size.width * clamped / 100)
                }
            }
            .frame(height: 5)
            Text(String(format: "%.1f%%", clamped)).monospacedDigit().frame(width: 44, alignment: .trailing)
        }
    }

    private var clamped: Double { percent.isFinite ? min(max(percent, 0), 100) : 0 }
}
