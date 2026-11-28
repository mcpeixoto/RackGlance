import SwiftUI
import RackCore
import RackStore

/// History charts for one host, reloaded when the range changes and every 30 s after.
struct OverviewTab: View {
    let hostID: UUID
    let range: HistoryRange
    /// Host sample interval in seconds; raw rows are this far apart.
    let interval: Int
    let cores: Int?
    @Environment(AppModel.self) private var model
    @State private var data: [MetricKey: [SeriesPoint]] = [:]
    @State private var loadedRange: HistoryRange?
    @State private var window: ClosedRange<Date> = Date()...Date()

    private static let keys: [MetricKey] = [
        .cpuPercent, .load1, .memPercent, .netRxBps, .netTxBps, .diskReadBps, .diskWriteBps, .gpuPercent, .gpuTempC,
    ]

    var body: some View {
        Group {
            if loadedRange == nil {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if data.values.allSatisfy(\.isEmpty) {
                ContentUnavailableView {
                    Label("No history yet", systemImage: "chart.xyaxis.line")
                } description: {
                    Text("RackGlance has no samples for this host in \(range.longName). Charts fill in as the host reports.")
                }
            } else {
                charts
            }
        }
        .task(id: range) {
            while !Task.isCancelled {
                await load()
                try? await Task.sleep(for: .seconds(30))
            }
        }
    }

    private var charts: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                chart("CPU", [series("CPU", .cpuPercent, .blue)], scale: .percent, fill: true, format: Formatting.percent)
                chart("Load", [series("Load (1 min)", .load1, .purple)],
                      rule: cores.map { ("\($0) cores", Double($0)) },
                      format: Formatting.load, axisFormat: Formatting.axisLoad)
                chart("Memory", [series("Memory", .memPercent, .green)], scale: .percent, fill: true,
                      format: Formatting.percent)
                chart("Network", [series("In", .netRxBps, .cyan), series("Out", .netTxBps, .orange)],
                      format: Formatting.bytesPerSecond)
                if has(.diskReadBps, .diskWriteBps) {
                    chart("Disk I/O", [series("Read", .diskReadBps, .teal), series("Write", .diskWriteBps, .pink)],
                          format: Formatting.bytesPerSecond)
                }
                if has(.gpuPercent) {
                    chart("GPU", [series("Utilization", .gpuPercent, .indigo)], scale: .percent, fill: true,
                          format: Formatting.percent)
                }
                if has(.gpuTempC) {
                    chart("GPU temperature", [series("Temperature", .gpuTempC, .red)], format: Formatting.temperature)
                }
            }
            .padding()
        }
    }

    private func chart(_ title: String, _ series: [ChartSeries], scale: ChartScale = .automatic,
                       rule: (label: String, value: Double)? = nil, fill: Bool = false,
                       format: @escaping (Double) -> String, axisFormat: ((Double) -> String)? = nil) -> some View {
        HistoryChart(title: title, series: series, range: loadedRange ?? range, xDomain: window,
                     maxGap: (loadedRange ?? range).resolution.maxGap(rawInterval: TimeInterval(interval)),
                     scale: scale, rule: rule, fill: fill, format: format, axisFormat: axisFormat)
    }

    private func has(_ keys: MetricKey...) -> Bool {
        keys.contains { !(data[$0] ?? []).isEmpty }
    }

    private func series(_ name: String, _ key: MetricKey, _ color: Color) -> ChartSeries {
        ChartSeries(name: name, color: color, points: data[key] ?? [])
    }

    private func load() async {
        let requested = range
        let dates = requested.dates()
        var loaded: [MetricKey: [SeriesPoint]] = [:]
        for key in Self.keys {
            loaded[key] = await model.history(hostID: hostID, key: key, range: dates)
        }
        guard !Task.isCancelled else { return }
        data = loaded
        window = dates
        loadedRange = requested
    }
}
