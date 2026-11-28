import Foundation

/// Time-series helpers for the history charts. A line drawn straight across missing samples
/// reads as a real trend (CPU easing from 100% to 48% over an hour the host was offline),
/// so the charts break the line wherever the store has a hole.
public enum SeriesGaps {
    /// Splits time-ordered `items` into runs whose consecutive timestamps are at most `maxGap`
    /// apart. Order inside each run is preserved; an empty input yields no runs.
    public static func split<T>(_ items: [T], maxGap: TimeInterval, time: (T) -> Date) -> [[T]] {
        guard let first = items.first else { return [] }
        var runs: [[T]] = []
        var current = [first]
        var last = time(first)
        for item in items.dropFirst() {
            let t = time(item)
            // A non-finite or non-positive gap limit means "never split".
            if maxGap.isFinite, maxGap > 0, t.timeIntervalSince(last) > maxGap {
                runs.append(current)
                current = []
            }
            current.append(item)
            last = t
        }
        runs.append(current)
        return runs
    }

    /// Convenience for plain (time, value) pairs.
    public static func split(_ points: [(Date, Double)], maxGap: TimeInterval) -> [[(Date, Double)]] {
        split(points, maxGap: maxGap, time: { $0.0 })
    }

    /// Index of the item closest in time to `date` in time-ordered `items`, or nil when the
    /// closest one is further than `tolerance` away (the pointer is over a gap) or `items` is empty.
    public static func nearestIndex<T>(_ items: [T], to date: Date, tolerance: TimeInterval = .infinity,
                                       time: (T) -> Date) -> Int? {
        guard !items.isEmpty else { return nil }
        var low = 0, high = items.count - 1
        while low < high {
            let mid = (low + high) / 2
            if time(items[mid]) < date { low = mid + 1 } else { high = mid }
        }
        var best = low
        if low > 0, abs(time(items[low - 1]).timeIntervalSince(date)) <= abs(time(items[low]).timeIntervalSince(date)) {
            best = low - 1
        }
        return abs(time(items[best]).timeIntervalSince(date)) <= tolerance ? best : nil
    }
}

extension Formatting {
    /// Chart axis labels for load: whole numbers stay whole ("75"), others get one decimal ("2.5").
    public static func axisLoad(_ value: Double) -> String {
        guard value.isFinite else { return placeholder }
        let rounded = (value * 10).rounded() / 10
        if rounded == rounded.rounded() { return String(format: "%.0f", rounded) }
        return String(format: "%.1f", rounded)
    }
}
