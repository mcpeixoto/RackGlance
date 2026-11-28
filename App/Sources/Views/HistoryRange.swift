import Foundation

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

    func dates(endingAt now: Date = Date()) -> ClosedRange<Date> {
        now.addingTimeInterval(-duration)...now
    }
}
