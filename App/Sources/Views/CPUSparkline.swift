import Charts
import SwiftUI
import RackCore

/// Last hour of CPU from the monitor's in-memory samples.
struct CPUSparkline: View {
    let samples: [MetricSample]

    var body: some View {
        let cutoff = Date().addingTimeInterval(-3600)
        let points = samples.filter { $0.timestamp >= cutoff }.compactMap { sample -> (Date, Double)? in
            guard let cpu = sample.values[.cpuPercent], cpu.isFinite else { return nil }
            return (sample.timestamp, min(max(cpu, 0), 100))
        }
        Chart {
            ForEach(points, id: \.0) { point in
                AreaMark(x: .value("Time", point.0), y: .value("CPU", point.1))
                    .foregroundStyle(Color.accentColor.opacity(0.15))
                LineMark(x: .value("Time", point.0), y: .value("CPU", point.1))
                    .foregroundStyle(Color.accentColor)
                    .lineStyle(StrokeStyle(lineWidth: 1))
            }
        }
        .chartYScale(domain: 0...100)
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .frame(height: 28)
        .accessibilityLabel("CPU, last hour")
    }
}
