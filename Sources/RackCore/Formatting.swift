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

    /// "17:03" for a time today, "Sun 09:15" for another day: when a paused poll resumes.
    public static func clockTime(_ date: Date, now: Date = Date(), timeZone: TimeZone = .current) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = timeZone
        f.dateFormat = calendar.isDate(date, inSameDayAs: now) ? "HH:mm" : "EEE HH:mm"
        return f.string(from: date)
    }

    /// Load averages: two decimals, "1.25".
    public static func load(_ value: Double) -> String {
        guard value.isFinite else { return placeholder }
        return String(format: "%.2f", value)
    }

    /// Memory in binary units with the familiar labels, as Activity Monitor and `free -h` count it:
    /// a 32 GiB machine shows "31.2 GB", not "33.5 GB". "512 MB", "3.4 GB", "128 GB".
    public static func memory(_ bytes: Double) -> String {
        guard bytes.isFinite else { return placeholder }
        let (scaled, unit) = memoryScale(max(0, bytes), reference: max(0, bytes))
        return "\(memoryNumber(scaled, unit: unit)) \(unit)"
    }

    /// "12.4 / 31.2 GB": both sides in the unit that suits the total, except that a sliver of a
    /// large total keeps its own unit ("9 MB / 6.0 GB") rather than rounding to "0.0".
    public static func memoryPair(used: Double, total: Double) -> String {
        guard used.isFinite, total.isFinite else { return placeholder }
        let (scaledTotal, unit) = memoryScale(max(0, total), reference: max(0, total))
        let divisor = scaledTotal > 0 ? max(0, total) / scaledTotal : 1
        let scaledUsed = max(0, used) / divisor
        if used <= 0 { return "0 / \(memoryNumber(scaledTotal, unit: unit)) \(unit)" }
        if (unit == "GB" || unit == "TB"), scaledUsed < 0.1 {
            return "\(memory(used)) / \(memoryNumber(scaledTotal, unit: unit)) \(unit)"
        }
        return "\(memoryNumber(scaledUsed, unit: unit)) / \(memoryNumber(scaledTotal, unit: unit)) \(unit)"
    }

    private static func memoryScale(_ bytes: Double, reference: Double) -> (Double, String) {
        let units = ["B", "KB", "MB", "GB", "TB"]
        var v = bytes, r = reference, i = 0
        while r >= 1024, i < units.count - 1 {
            v /= 1024; r /= 1024; i += 1
        }
        return (v, units[i])
    }

    /// GB and up keep one decimal, so "6.0 GB" of VRAM reads as a card size; smaller units are whole.
    private static func memoryNumber(_ v: Double, unit: String) -> String {
        (unit == "GB" || unit == "TB") && v < 100 ? String(format: "%.1f", v) : String(format: "%.0f", v)
    }

    /// "10 W", "10.4 W" below 100.
    public static func watts(_ value: Double) -> String {
        guard value.isFinite else { return placeholder }
        return value < 100 ? String(format: "%.1f W", max(0, value)) : String(format: "%.0f W", value)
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
