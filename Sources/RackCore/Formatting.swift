import Foundation

/// Short, locale-independent strings for the UI. Values arrive from remote hosts, so NaN,
/// infinity and negatives must print as something sensible instead of trapping.
public enum Formatting {
    public static let placeholder = "-"

    /// Decimal units like network tools use: "512 B/s", "12.3 MB/s", "123 MB/s".
    public static func bytesPerSecond(_ value: Double) -> String {
        guard value.isFinite else { return placeholder }
        return bytes(value) + "/s"
    }

    /// Decimal units: "512 B", "1.5 GB".
    public static func bytes(_ value: Double) -> String {
        guard value.isFinite else { return placeholder }
        var v = max(0, value)
        let units = ["B", "KB", "MB", "GB", "TB", "PB"]
        var index = 0
        while v >= 1000, index < units.count - 1 {
            v /= 1000
            index += 1
        }
        if index == 0 { return "\(Int(v.rounded())) B" }
        // Rounding 999.96 up would print "1000.0 KB"; step up a unit instead.
        if v.rounded(toPlaces: 1) >= 1000, index < units.count - 1 {
            v /= 1000
            index += 1
        }
        let text = v < 100 ? String(format: "%.1f", v) : String(format: "%.0f", v)
        return "\(text) \(units[index])"
    }

    /// "87%". Not clamped: a reading above 100 is shown as reported.
    public static func percent(_ value: Double) -> String {
        guard value.isFinite else { return placeholder }
        return String(format: "%.0f%%", value)
    }

    /// Two most significant units: "10d 4h", "4h 12m", "12m", "45s".
    public static func uptime(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite, seconds >= 0 else { return placeholder }
        let total = seconds >= Double(Int.max) ? Int.max : Int(seconds)
        let days = total / 86_400
        let hours = (total % 86_400) / 3600
        let minutes = (total % 3600) / 60
        if days > 0 { return "\(days)d \(hours)h" }
        if hours > 0 { return "\(hours)h \(minutes)m" }
        if minutes > 0 { return "\(minutes)m" }
        return "\(total)s"
    }

    /// "12 s ago", "3 min ago", "2 h ago", "4 d ago". A date in the future (clock skew) is "just now".
    public static func relative(_ date: Date, now: Date = Date()) -> String {
        let elapsed = now.timeIntervalSince(date)
        guard elapsed.isFinite else { return placeholder }
        if elapsed < 1 { return "just now" }
        let s = Int(min(elapsed, Double(Int.max / 2)))
        if s < 60 { return "\(s) s ago" }
        if s < 3600 { return "\(s / 60) min ago" }
        if s < 86_400 { return "\(s / 3600) h ago" }
        return "\(s / 86_400) d ago"
    }

    /// Load averages: two decimals, "1.25".
    public static func load(_ value: Double) -> String {
        guard value.isFinite else { return placeholder }
        return String(format: "%.2f", value)
    }

    /// "64°C".
    public static func temperature(_ celsius: Double) -> String {
        guard celsius.isFinite else { return placeholder }
        return String(format: "%.0f°C", celsius)
    }
}

private extension Double {
    func rounded(toPlaces places: Int) -> Double {
        let factor = pow(10, Double(places))
        return (self * factor).rounded() / factor
    }
}
