import Foundation
import RackStore

enum HistoryRange: String, CaseIterable, Identifiable {
    case hour = "1h", day = "24h", week = "7d", month = "30d"

    var id: String { rawValue }

    var duration: TimeInterval {
        switch self {
        case .hour: 3600
        case .day: 86_400
        case .week: 7 * 86_400
        case .month: 30 * 86_400
        }
    }

    /// Same choice the store makes when asked for this span.
    var resolution: Resolution { MetricStore.resolution(for: duration) }

    var longName: String {
        switch self {
        case .hour: "the last hour"
        case .day: "the last 24 hours"
        case .week: "the last 7 days"
        case .month: "the last 30 days"
        }
    }

    /// Hover readout: time of day for short spans, date and time for long ones.
    var readoutFormat: Date.FormatStyle {
        switch self {
        case .hour, .day: .dateTime.hour().minute().second()
        case .week, .month: .dateTime.month(.abbreviated).day().hour().minute()
        }
    }

    var axisFormat: Date.FormatStyle {
        switch self {
        case .hour, .day: .dateTime.hour().minute()
        case .week, .month: .dateTime.month(.abbreviated).day()
        }
    }

    /// Calendar-aligned time-axis ticks. Ticks in the last few percent of the span are dropped:
    /// their labels would hang past the plot and get clipped.
    func axisTicks(in domain: ClosedRange<Date>, calendar: Calendar = .current) -> [Date] {
        let (component, step): (Calendar.Component, Int) = switch self {
        case .hour: (.minute, 15)
        case .day: (.hour, 4)
        case .week: (.day, 1)
        case .month: (.day, 5)
        }
        let cutoff = domain.upperBound.addingTimeInterval(-0.06 * duration)
        var ticks: [Date] = []
        // Start from the beginning of the enclosing day so ticks land on round values.
        var tick = calendar.startOfDay(for: domain.lowerBound)
        while tick <= cutoff, ticks.count < 400 {
            if tick >= domain.lowerBound { ticks.append(tick) }
            guard let next = calendar.date(byAdding: component, value: step, to: tick) else { break }
            tick = next
        }
        return ticks
    }

    func dates(endingAt now: Date = Date()) -> ClosedRange<Date> {
        now.addingTimeInterval(-duration)...now
    }
}
