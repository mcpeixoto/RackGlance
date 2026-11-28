import Charts
import SwiftUI
import RackStore

struct ChartSeries: Identifiable {
    let name: String
    let points: [SeriesPoint]
    var id: String { name }
}

/// Average line over a min-max band, one colour per series.
struct HistoryChart: View {
    let title: String
    let series: [ChartSeries]
    var yDomain: ClosedRange<Double>?
    var rule: (label: String, value: Double)?
    let format: (Double) -> String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.headline)
            if series.allSatisfy({ $0.points.isEmpty }) {
                Text("No data for this range")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 120)
            } else {
                chart.frame(height: 140)
            }
        }
    }

    private var chart: some View {
        Chart {
            ForEach(series) { s in
                ForEach(s.points, id: \.timestamp) { p in
                    AreaMark(x: .value("Time", p.timestamp),
                             yStart: .value("Min", p.min),
                             yEnd: .value("Max", p.max),
                             series: .value("Series", s.name))
                        .foregroundStyle(by: .value("Series", s.name))
                        .opacity(0.2)
                    LineMark(x: .value("Time", p.timestamp),
                             y: .value("Average", p.avg),
                             series: .value("Series", s.name))
                        .foregroundStyle(by: .value("Series", s.name))
                        .lineStyle(StrokeStyle(lineWidth: 1.5))
                }
            }
            if let rule {
                RuleMark(y: .value(rule.label, rule.value))
                    .foregroundStyle(.secondary)
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    .annotation(position: .top, alignment: .leading) {
                        Text(rule.label).font(.caption2).foregroundStyle(.secondary)
                    }
            }
        }
        .chartYScale(domain: yDomain ?? automaticDomain)
        .chartLegend(series.count > 1 ? .visible : .hidden)
        .chartYAxis {
            AxisMarks { value in
                AxisGridLine()
                AxisValueLabel {
                    if let v = value.as(Double.self) { Text(format(v)).monospacedDigit() }
                }
            }
        }
    }

    /// Includes zero and the rule so a flat series and the core-count line stay in view.
    private var automaticDomain: ClosedRange<Double> {
        let highs = series.flatMap { $0.points.map(\.max) }.filter(\.isFinite)
        var top = highs.max() ?? 1
        if let rule, rule.value.isFinite { top = Swift.max(top, rule.value) }
        return 0...Swift.max(top * 1.1, 0.01)
    }
}
