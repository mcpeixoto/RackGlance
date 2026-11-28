import Foundation

/// Turns ssh's stderr into a short reason a person can act on. The raw text stays available
/// in the UI as a tooltip; this is only the headline.
public enum SSHErrorText {
    private static let rules: [(needles: [String], text: String)] = [
        (["could not resolve hostname", "nodename nor servname", "name or service not known"], "Host name not found"),
        (["connection timed out", "operation timed out", "timed out"], "Connection timed out"),
        (["connection refused"], "Connection refused"),
        (["host key verification failed", "remote host identification has changed"], "Host key changed or unknown"),
        (["permission denied", "too many authentication failures"], "SSH authentication failed"),
        (["network is unreachable", "no route to host"], "Network unreachable"),
    ]

    public static func friendly(_ raw: String) -> String {
        let lower = raw.lowercased()
        for rule in rules where rule.needles.contains(where: lower.contains) {
            return rule.text
        }
        let lines = raw.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        return lines.last ?? "Connection failed"
    }
}

/// Colour bands shared by the bars and the sparkline: below 75 normal, 75 warns, 90 is critical.
public enum UsageLevel: Sendable, Equatable {
    case normal, elevated, critical

    public init(percent: Double) {
        guard percent.isFinite else { self = .normal; return }
        switch percent {
        case 90...: self = .critical
        case 75..<90: self = .elevated
        default: self = .normal
        }
    }

    /// Load per core: one runnable task per core is saturated, two is overloaded.
    public init(load: Double, cores: Int) {
        guard cores > 0, load.isFinite else { self = .normal; return }
        let ratio = load / Double(cores)
        switch ratio {
        case 2...: self = .critical
        case 1..<2: self = .elevated
        default: self = .normal
        }
    }
}

public extension Formatting {
    /// Load average with one decimal for the compact card row: "63.5".
    static func loadShort(_ value: Double) -> String {
        guard value.isFinite else { return placeholder }
        return String(format: "%.1f", value)
    }

    /// "5.3× cores"; nil without a core count.
    static func loadPerCore(_ load: Double, cores: Int) -> String? {
        guard cores > 0, load.isFinite else { return nil }
        return String(format: "%.1f× cores", max(0, load) / Double(cores))
    }

    /// "3 of 4 hosts up", "1 host up", "No hosts enabled".
    static func hostsUp(_ up: Int, of total: Int) -> String {
        guard total > 0 else { return "No hosts enabled" }
        if up == total { return total == 1 ? "1 host up" : "All \(total) hosts up" }
        return "\(up) of \(total) hosts up"
    }

    /// "1 alert", "6 alerts".
    static func count(_ n: Int, _ singular: String, _ plural: String? = nil) -> String {
        "\(n) " + (n == 1 ? singular : (plural ?? singular + "s"))
    }
}
