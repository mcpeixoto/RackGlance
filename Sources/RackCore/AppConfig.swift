import Foundation

public enum MenuBarStyle: String, Codable, Sendable, CaseIterable {
    case dot, dotAndWorstCPU, sparkline
}

/// Opt-in polling of GitHub for jobs waiting on a runner, through the user's `gh` CLI.
public struct GitHubQueueConfig: Codable, Sendable, Equatable {
    public var enabled: Bool
    public var intervalSeconds: Int
    /// Seconds between polls when the config does not say.
    public static let defaultInterval = 60
    /// The poller never runs faster than this, whatever the config says. Since 0.4.1 the real
    /// bound on spend is `GitHubBudget` (hourly cap, pause when the account runs low, free 304s).
    public static let minimumInterval = 60

    public init(enabled: Bool = false, intervalSeconds: Int = defaultInterval) {
        self.enabled = enabled; self.intervalSeconds = intervalSeconds
    }

    private enum CodingKeys: String, CodingKey { case enabled, intervalSeconds }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = (try? c.decodeIfPresent(Bool.self, forKey: .enabled)) ?? false
        intervalSeconds = (try? c.decodeIfPresent(Int.self, forKey: .intervalSeconds)) ?? Self.defaultInterval
    }

    /// Below 15 s a few repos would burn through the API rate limit.
    public var effectiveInterval: Int { max(15, intervalSeconds) }
    /// What the poller actually uses: never faster than `minimumInterval`.
    public var pollInterval: Int { max(Self.minimumInterval, effectiveInterval) }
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
    public var githubQueue = GitHubQueueConfig()

    public init(version: Int = 1, hosts: [HostConfig] = [], rules: [AlertRule] = AlertRule.defaults,
                menuBarStyle: MenuBarStyle = .dotAndWorstCPU, notificationsEnabled: Bool = true, launchAtLogin: Bool = false,
                githubQueue: GitHubQueueConfig = GitHubQueueConfig()) {
        self.version = version; self.hosts = hosts; self.rules = rules; self.menuBarStyle = menuBarStyle
        self.notificationsEnabled = notificationsEnabled; self.launchAtLogin = launchAtLogin
        self.githubQueue = githubQueue
    }

    private enum CodingKeys: String, CodingKey {
        case version, hosts, rules, menuBarStyle, notificationsEnabled, launchAtLogin, githubQueue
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
        // Older configs have no key; a malformed one must not cost the user their hosts.
        githubQueue = (try? c.decodeIfPresent(GitHubQueueConfig.self, forKey: .githubQueue)) ?? GitHubQueueConfig()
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
