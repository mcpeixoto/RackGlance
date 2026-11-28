import Foundation

extension Resolution {
    /// Spacing between consecutive stored points: the host's sample interval for raw rows,
    /// the bucket size for rollups.
    public func step(rawInterval: TimeInterval) -> TimeInterval {
        switch self {
        case .raw: max(rawInterval, 1)
        case .minute: 60
        case .quarterHour: 900
        }
    }

    /// Largest spacing still drawn as one continuous line. Three steps tolerates a late or
    /// dropped sample without hiding a real outage.
    public func maxGap(rawInterval: TimeInterval) -> TimeInterval {
        3 * step(rawInterval: rawInterval)
    }
}
