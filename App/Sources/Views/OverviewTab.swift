import SwiftUI
import RackCore
import RackStore

/// History charts for one host, reloaded when the range changes and every 30 s after.
struct OverviewTab: View {
    let hostID: UUID
    let cores: Int?
    let hasGPU: Bool
    @Environment(AppModel.self) private var model
    @State private var range: HistoryRange = .hour
    @State private var data: [MetricKey: [SeriesPoint]] = [:]

    private static let keys: [MetricKey] = [
        .cpuPercent, .load1, .memPercent, .netRxBps, .netTxBps, .diskReadBps, .diskWriteBps, .gpuPercent,
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Picker("Range", selection: $range) {
                    ForEach(HistoryRange.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: 280)

                HistoryChart(title: "CPU", series: [series("CPU", .cpuPercent)], yDomain: 0...100,
                             format: Formatting.percent)
                HistoryChart(title: "Load", series: [series("Load (1 min)", .load1)],
                             rule: cores.map { ("\($0) cores", Double($0)) }, format: Formatting.load)
                HistoryChart(title: "Memory", series: [series("Memory", .memPercent)], yDomain: 0...100,
                             format: Formatting.percent)
                HistoryChart(title: "Network", series: [series("In", .netRxBps), series("Out", .netTxBps)],
                             format: Formatting.bytesPerSecond)
                HistoryChart(title: "Disk I/O", series: [series("Read", .diskReadBps), series("Write", .diskWriteBps)],
                             format: Formatting.bytesPerSecond)
                if hasGPU || !(data[.gpuPercent] ?? []).isEmpty {
                    HistoryChart(title: "GPU", series: [series("GPU", .gpuPercent)], yDomain: 0...100,
                                 format: Formatting.percent)
                }
            }
            .padding()
        }
        .task(id: range) {
            while !Task.isCancelled {
                await load()
                try? await Task.sleep(for: .seconds(30))
            }
        }
    }

    private func series(_ name: String, _ key: MetricKey) -> ChartSeries {
        ChartSeries(name: name, points: data[key] ?? [])
    }

    private func load() async {
        let dates = range.dates()
        var loaded: [MetricKey: [SeriesPoint]] = [:]
        for key in Self.keys {
            loaded[key] = await model.history(hostID: hostID, key: key, range: dates)
        }
        guard !Task.isCancelled else { return }
        data = loaded
    }
}
