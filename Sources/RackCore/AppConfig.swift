import Foundation

public enum MenuBarStyle: String, Codable, Sendable, CaseIterable {
    case dot, dotAndWorstCPU, sparkline
}

/// Everything the app persists besides metric history. Decoding is lenient so a config written
/// by an older or newer build still loads instead of wiping the user's hosts.
public struct AppConfig: Codable, Sendable, Equatable {
    public var version: Int = 1
    public var hosts: [HostConfig]
    public var rules: [AlertRule]
    public var menuBarStyle: MenuBarStyle = .dotAndWorstCPU
    public var notificationsEnabled = true
    public var launchAtLogin = false

    public init(version: Int = 1, hosts: [HostConfig] = [], rules: [AlertRule] = AlertRule.defaults,
                menuBarStyle: MenuBarStyle = .dotAndWorstCPU, notificationsEnabled: Bool = true, launchAtLogin: Bool = false) {
        self.version = version; self.hosts = hosts; self.rules = rules; self.menuBarStyle = menuBarStyle
        self.notificationsEnabled = notificationsEnabled; self.launchAtLogin = launchAtLogin
    }

    private enum CodingKeys: String, CodingKey {
        case version, hosts, rules, menuBarStyle, notificationsEnabled, launchAtLogin
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
        hosts = try c.decodeIfPresent([HostConfig].self, forKey: .hosts) ?? []
        rules = try c.decodeIfPresent([AlertRule].self, forKey: .rules) ?? AlertRule.defaults
        // An unknown style (from a newer build) falls back rather than failing the whole file.
        let style = try? c.decodeIfPresent(String.self, forKey: .menuBarStyle)
        menuBarStyle = style.flatMap(MenuBarStyle.init(rawValue:)) ?? .dotAndWorstCPU
        notificationsEnabled = try c.decodeIfPresent(Bool.self, forKey: .notificationsEnabled) ?? true
        launchAtLogin = try c.decodeIfPresent(Bool.self, forKey: .launchAtLogin) ?? false
    }

    public static func decode(_ data: Data) throws -> AppConfig {
        try JSONDecoder().decode(AppConfig.self, from: data)
    }

    public func encode() -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        // Every field is plain Codable data, so encoding cannot fail in practice.
        return (try? encoder.encode(self)) ?? Data("{}".utf8)
    }
}
