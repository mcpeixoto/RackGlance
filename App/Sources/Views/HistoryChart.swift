import Charts
import SwiftUI
import RackCore
import RackStore

struct ChartSeries: Identifiable {
    let name: String
    let color: Color
    let points: [SeriesPoint]
    var id: String { name }
}

/// How the y axis is laid out and labelled.
enum ChartScale {
    /// Fixed 0-100 with quarter ticks.
    case percent
    /// From zero to a little above the data (and the reference rule, if any).
    case automatic

    var fixedDomain: ClosedRange<Double>? { self == .percent ? 0...100 : nil }
}

/// One history chart: an average line per series, broken wherever samples are missing,
/// with a min-max band for rollups (or a soft fill for `fill`) and a hover readout.
struct HistoryChart: View {
    let title: String
    let series: [ChartSeries]
    let range: HistoryRange
    let xDomain: ClosedRange<Date>
    /// Consecutive points further apart than this are drawn as separate lines.
    let maxGap: TimeInterval
    var scale: ChartScale = .automatic
    var rule: (label: String, value: Double)?
    var fill = false
    /// Readout and legend values.
    let format: (Double) -> String
    /// Axis labels; defaults to `format`.
    var axisFormat: ((Double) -> String)?

    @State private var selection: Date?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.headline)
                Spacer()
                legend
            }
            if series.allSatisfy({ $0.points.isEmpty }) {
                HStack(spacing: 6) {
                    Image(systemName: "chart.line.downtrend.xyaxis")
                    Text("No \(title.lowercased()) data in \(range.longName)")
                }
                .font(.callout)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 80)
                .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8))
            } else {
                chart.frame(height: 150)
            }
        }
    }

    /// Series name with its latest value, standing in for the Charts legend.
    private var legend: some View {
        HStack(spacing: 12) {
            ForEach(series) { s in
                HStack(spacing: 4) {
                    Circle().fill(s.color).frame(width: 7, height: 7)
                    Text(s.name).foregroundStyle(.secondary)
                    if let last = s.points.last { Text(format(last.avg)).monospacedDigit() }
                }
            }
        }
        .font(.caption)
    }

    // MARK: - Chart

    private struct Segment: Identifiable {
        let id: String
        let name: String
        let color: Color
        let points: [SeriesPoint]
    }

    private var segments: [Segment] {
        series.flatMap { s in
            SeriesGaps.split(s.points, maxGap: maxGap, time: \.timestamp).enumerated().map { i, run in
                Segment(id: "\(s.name)#\(i)", name: s.name, color: s.color, points: run)
            }
        }
    }

    /// Raw rows have min == max, so the band only means something for rollups.
    private var showBand: Bool { !fill && range.resolution != .raw }

    private var chart: some View {
        Chart {
            ForEach(segments) { seg in
                ForEach(seg.points, id: \.timestamp) { p in
                    if fill {
                        AreaMark(x: .value("Time", p.timestamp),
                                 yStart: .value("Base", 0),
                                 yEnd: .value(seg.name, p.avg),
                                 series: .value("Segment", seg.id))
                            .foregroundStyle(LinearGradient(colors: [seg.color.opacity(0.32), seg.color.opacity(0.03)],
                                                            startPoint: .top, endPoint: .bottom))
                    } else if showBand {
                        AreaMark(x: .value("Time", p.timestamp),
                                 yStart: .value("Min", p.min),
                                 yEnd: .value("Max", p.max),
                                 series: .value("Segment", seg.id))
                            .foregroundStyle(seg.color.opacity(0.15))
                    }
                    LineMark(x: .value("Time", p.timestamp),
                             y: .value(seg.name, p.avg),
                             series: .value("Segment", seg.id))
                        .foregroundStyle(by: .value("Series", seg.name))
                        .lineStyle(StrokeStyle(lineWidth: 1.5, lineJoin: .round))
                    // A lone sample between two gaps has no line to sit on.
                    if seg.points.count == 1 {
                        PointMark(x: .value("Time", p.timestamp), y: .value(seg.name, p.avg))
                            .foregroundStyle(by: .value("Series", seg.name))
                            .symbolSize(14)
                    }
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
            if let readout = selection.flatMap(readout(at:)) {
                RuleMark(x: .value("Selected", readout.date))
                    .foregroundStyle(Color.secondary.opacity(0.7))
                    .lineStyle(StrokeStyle(lineWidth: 1))
                    .annotation(position: .top, alignment: .center, spacing: 0,
                                overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                        ReadoutView(readout: readout, timeFormat: range.readoutFormat, format: format)
                    }
            }
        }
        .chartForegroundStyleScale(domain: series.map(\.name), range: series.map(\.color))
        .chartLegend(.hidden)
        .chartXScale(domain: xDomain)
        .chartYScale(domain: scale.fixedDomain ?? automaticDomain)
        .chartXSelection(value: $selection)
        .chartXAxis {
            AxisMarks(values: range.axisTicks(in: xDomain)) { _ in
                AxisGridLine()
                AxisTick()
                AxisValueLabel(format: range.axisFormat)
            }
        }
        .chartYAxis {
            if scale == .percent {
                AxisMarks(values: [0, 25, 50, 75, 100]) { value in axisMark(value) }
            } else {
                AxisMarks(values: .automatic(desiredCount: 4)) { value in axisMark(value) }
            }
        }
    }

    @AxisMarkBuilder
    private func axisMark(_ value: AxisValue) -> some AxisMark {
        AxisGridLine()
        AxisValueLabel {
            // A fixed label width keeps every chart's plot area, and so its time axis, aligned.
            if let v = value.as(Double.self) {
                Text((axisFormat ?? format)(v)).monospacedDigit().frame(width: 64, alignment: .leading)
            }
        }
    }

    /// Includes zero and the rule so a flat series and the core-count line stay in view.
    private var automaticDomain: ClosedRange<Double> {
        let highs = series.flatMap { $0.points.map(showBand ? \.max : \.avg) }.filter(\.isFinite)
        var top = highs.max() ?? 1
        if let rule, rule.value.isFinite { top = Swift.max(top, rule.value) }
        return 0...Swift.max(top * 1.1, 0.01)
    }

    // MARK: - Hover

    struct Readout {
        let date: Date
        let values: [(name: String, color: Color, value: Double?)]
    }

    /// Snaps to the nearest stored point; a series with nothing within `maxGap` of it shows a dash.
    private func readout(at date: Date) -> Readout? {
        let snapped = series.compactMap { s -> Date? in
            SeriesGaps.nearestIndex(s.points, to: date, tolerance: maxGap, time: \.timestamp).map { s.points[$0].timestamp }
        }.min { abs($0.timeIntervalSince(date)) < abs($1.timeIntervalSince(date)) }
        guard let snapped else { return nil }
        let values = series.map { s in
            let i = SeriesGaps.nearestIndex(s.points, to: snapped, tolerance: maxGap, time: \.timestamp)
            return (name: s.name, color: s.color, value: i.map { s.points[$0].avg })
        }
        return Readout(date: snapped, values: values)
    }
}

private struct ReadoutView: View {
    let readout: HistoryChart.Readout
    let timeFormat: Date.FormatStyle
    let format: (Double) -> String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(readout.date, format: timeFormat).foregroundStyle(.secondary)
            ForEach(readout.values, id: \.name) { v in
                HStack(spacing: 4) {
                    Circle().fill(v.color).frame(width: 6, height: 6)
                    if readout.values.count > 1 { Text(v.name) }
                    Text(v.value.map(format) ?? Formatting.placeholder).monospacedDigit().fontWeight(.medium)
                }
            }
        }
        .font(.caption)
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.separator))
    }
}
