import Foundation

// The queue poll shares the user's GitHub REST quota (5,000 requests an hour for a user
// token) with everything else they run through gh. Version 0.3.0 polled every repository a
// runner serves every minute and used it all up. Everything here exists so that cannot happen
// again: conditional requests, a hard cap on our own spend, a pause while the user's quota is
// low, and a schedule that visits idle repositories rarely.

// MARK: - `gh api --include` output

/// One response as `gh api --include` prints it: the status line, the headers, a blank line,
/// then the body. gh exits non-zero for anything that is not 2xx, a 304 included, so callers
/// go by `status` here and not by the exit code.
public struct GitHubResponse: Sendable, Equatable {
    public var status: Int
    /// Header names lowercased; a repeated header keeps its last value.
    public var headers: [String: String]
    public var body: Data

    public init(status: Int, headers: [String: String] = [:], body: Data = Data()) {
        self.status = status; self.headers = headers; self.body = body
    }

    public static func parse(_ output: Data) -> GitHubResponse? {
        // The header block is ASCII; the body is copied out as bytes untouched.
        let bytes = [UInt8](output)
        guard let end = headerEnd(bytes) else { return nil }
        let head = String(decoding: bytes[..<end.headerStop], as: UTF8.self)
        var lines = head.split(omittingEmptySubsequences: true) { $0 == "\n" || $0 == "\r\n" || $0 == "\r" }
            .map { $0.trimmingCharacters(in: .whitespaces) }
        guard !lines.isEmpty else { return nil }
        let statusLine = lines.removeFirst()
        // "HTTP/2.0 304 Not Modified"
        let parts = statusLine.split(separator: " ", maxSplits: 2)
        guard parts.count >= 2, parts[0].hasPrefix("HTTP/"), let code = Int(parts[1]), (100...599).contains(code) else {
            return nil
        }
        var headers: [String: String] = [:]
        for line in lines {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let name = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            guard !name.isEmpty else { continue }
            headers[name] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        return GitHubResponse(status: code, headers: headers, body: Data(bytes[end.bodyStart...]))
    }

    /// Index where the headers stop and where the body starts: the first empty line, CRLF or LF.
    private static func headerEnd(_ b: [UInt8]) -> (headerStop: Int, bodyStart: Int)? {
        var i = 0
        while i < b.count {
            if b[i] == 10 {
                if i + 1 < b.count, b[i + 1] == 10 { return (i, i + 2) }
                if i + 2 < b.count, b[i + 1] == 13, b[i + 2] == 10 { return (i, i + 3) }
            }
            i += 1
        }
        // Headers with no body at all (a 304 can end right after the last header line).
        return b.isEmpty ? nil : (b.count, b.count)
    }

    public var isNotModified: Bool { status == 304 }
    public var isSuccess: Bool { (200..<300).contains(status) }
    public var etag: String? { headers["etag"].flatMap { $0.isEmpty ? nil : $0 } }
    public var rateLimit: Int? { headers["x-ratelimit-limit"].flatMap(Int.init) }
    public var rateRemaining: Int? { headers["x-ratelimit-remaining"].flatMap(Int.init) }
    public var rateReset: Date? {
        headers["x-ratelimit-reset"].flatMap(Double.init).map(Date.init(timeIntervalSince1970:))
    }
    /// Seconds, as GitHub sends it on secondary rate limits. The HTTP-date form is not used by GitHub.
    public var retryAfter: Int? { headers["retry-after"].flatMap(Int.init).map { max(0, $0) } }

    /// Primary or secondary rate limit: 429, or a 403 that says so through its headers or body.
    public var isRateLimited: Bool {
        if status == 429 { return true }
        guard status == 403 else { return false }
        if rateRemaining == 0 || retryAfter != nil { return true }
        return String(decoding: body, as: UTF8.self).lowercased().contains("rate limit")
    }

    /// What a failed response means for the Settings line.
    public var error: GitHubCLIError? {
        if isSuccess || isNotModified { return nil }
        if isRateLimited { return .rateLimited }
        if status == 401 { return .notAuthenticated }
        let message = (try? JSONDecoder().decode(Message.self, from: body))?.message
        return .http("\(message ?? "GitHub API error") (HTTP \(status))")
    }

    private struct Message: Decodable { let message: String? }
}

extension GitHubCLI {
    /// `gh api --include` with the cached ETag, so an unchanged answer comes back as a free 304.
    public static func conditionalArguments(path: String, etag: String?) -> [String] {
        var args = ["api", "--include"]
        if let etag, !etag.isEmpty { args += ["-H", "If-None-Match: \(etag)"] }
        return args + [path]
    }

    public static func runsPath(repo: String) -> String { "repos/\(repo)/actions/runs?status=queued&per_page=20" }

    public static func jobsPath(repo: String, runID: Int) -> String {
        "repos/\(repo)/actions/runs/\(runID)/jobs?filter=latest&per_page=50"
    }

    /// `gh api rate_limit`, which GitHub does not count against the limit.
    public static let rateLimitArguments = ["api", "rate_limit"]

    /// The core bucket from `gh api rate_limit`.
    public static func decodeRateLimit(_ data: Data) -> (limit: Int, remaining: Int, reset: Date)? {
        struct Page: Decodable {
            struct Bucket: Decodable { let limit: Int; let remaining: Int; let reset: Double }
            struct Resources: Decodable { let core: Bucket }
            let resources: Resources
        }
        guard let core = try? JSONDecoder().decode(Page.self, from: data).resources.core else { return nil }
        return (core.limit, core.remaining, Date(timeIntervalSince1970: core.reset))
    }
}

// MARK: - Budget

/// How many GitHub requests RackGlance may make, from what it has spent itself and what the
/// response headers say is left of the user's quota.
public struct GitHubBudget: Sendable, Equatable {
    /// Counted requests RackGlance may make in any rolling hour: 6% of a user's 5,000.
    public static let defaultHourlyCap = 300
    /// Below this many requests left on the user's quota, the queue stops until the reset.
    public static let defaultPauseBelow = 1500
    /// A secondary limit without Retry-After: GitHub asks for at least a minute.
    public static let secondaryLimitWait: TimeInterval = 60
    public static let window: TimeInterval = 3600

    public var hourlyCap: Int
    public var pauseBelow: Int
    /// Times of requests GitHub counted, newest last, within the last hour.
    public private(set) var spent: [Date] = []
    public private(set) var remaining: Int?
    public private(set) var reset: Date?
    public private(set) var retryAfterUntil: Date?
    /// Last time the quota was read from `gh api rate_limit`.
    public private(set) var checkedQuotaAt: Date?

    public init(hourlyCap: Int = defaultHourlyCap, pauseBelow: Int = defaultPauseBelow) {
        self.hourlyCap = hourlyCap; self.pauseBelow = pauseBelow
    }

    public enum State: Sendable, Equatable {
        /// May make up to this many requests now.
        case available(Int)
        /// The user's quota is below `pauseBelow`; nothing until it resets.
        case quotaLow(until: Date)
        /// RackGlance spent its own hourly cap.
        case ownCap(until: Date)
        /// GitHub asked us to back off (Retry-After or a rate-limit response).
        case backingOff(until: Date)

        public var pausedUntil: Date? {
            switch self {
            case .available: nil
            case .quotaLow(let d), .ownCap(let d), .backingOff(let d): d
            }
        }
    }

    public func state(at now: Date) -> State {
        if let until = retryAfterUntil, until > now { return .backingOff(until: until) }
        // A known reset in the past means the quota is full again, whatever `remaining` said.
        let quotaKnown = reset.map { $0 > now } ?? (remaining != nil)
        if quotaKnown, let remaining, remaining < pauseBelow {
            return .quotaLow(until: reset ?? now.addingTimeInterval(Self.window))
        }
        let recent = spent.filter { now.timeIntervalSince($0) < Self.window }
        var allowance = hourlyCap - recent.count
        if quotaKnown, let remaining { allowance = min(allowance, remaining - pauseBelow) }
        if allowance <= 0 {
            // The oldest request in the window drops out an hour after it was made.
            let until = recent.first.map { $0.addingTimeInterval(Self.window) } ?? now.addingTimeInterval(60)
            return .ownCap(until: until)
        }
        return .available(allowance)
    }

    /// Spent requests in the last hour.
    public func spentLastHour(at now: Date) -> Int { spent.filter { now.timeIntervalSince($0) < Self.window }.count }

    /// Records one response. A 304 is free; every other answer is assumed to count.
    public mutating func record(_ response: GitHubResponse, at now: Date) {
        if !response.isNotModified { spent.append(now) }
        if let r = response.rateRemaining { remaining = r }
        if let r = response.rateReset { reset = r }
        if response.isRateLimited {
            let wait: Date
            if let s = response.retryAfter {
                wait = now.addingTimeInterval(TimeInterval(max(1, s)))
            } else if response.rateRemaining == 0, let r = response.rateReset, r > now {
                wait = r
            } else {
                wait = now.addingTimeInterval(Self.secondaryLimitWait)
            }
            retryAfterUntil = max(retryAfterUntil ?? wait, wait)
        }
        prune(now)
    }

    /// A call whose reply could not be read (gh failed before printing a status line). It may
    /// still have reached GitHub, so it counts.
    public mutating func recordUnknown(at now: Date) {
        spent.append(now)
        prune(now)
    }

    /// The quota as `gh api rate_limit` reports it.
    public mutating func recordQuota(remaining: Int, reset: Date, at now: Date) {
        self.remaining = remaining
        self.reset = reset
        checkedQuotaAt = now
    }

    /// The free rate_limit call is worth making at most every 10 minutes, and always first.
    public func shouldCheckQuota(at now: Date, every: TimeInterval = 600) -> Bool {
        guard let at = checkedQuotaAt else { return true }
        return now.timeIntervalSince(at) >= every
    }

    private mutating func prune(_ now: Date) {
        spent.removeAll { now.timeIntervalSince($0) >= Self.window }
    }
}

// MARK: - Which repositories to ask about

public enum GitHubQueueSchedule {
    /// A repository is hot for this long after a job finished on one of our runners.
    public static let hotWindow: TimeInterval = 2 * 3600
    /// Each idle repository is asked about roughly this often.
    public static let coldRevisit: TimeInterval = 15 * 60
    /// Requests one cycle may make, runs and jobs calls together.
    public static let maxPerCycle = 20

    /// Repositories with a job running now, one finished in the last two hours, or a job that
    /// was queued last cycle. Compared lowercased: GitHub slugs are case-insensitive.
    public static func hotRepos(running: [CIJob], finished: [CIFinishedJob], queuedLastCycle: Set<String>,
                                now: Date, window: TimeInterval = hotWindow) -> Set<String> {
        var hot = Set(queuedLastCycle.map { $0.lowercased() })
        for job in running where !job.repo.isEmpty { hot.insert(job.repo.lowercased()) }
        for job in finished where !job.repo.isEmpty {
            guard let at = job.finished ?? job.started, now.timeIntervalSince(at) < window else { continue }
            hot.insert(job.repo.lowercased())
        }
        return hot
    }

    /// How many idle repositories to visit per cycle so each comes round about every `revisit`.
    public static func coldPerCycle(coldCount: Int, interval: Int, revisit: TimeInterval = coldRevisit) -> Int {
        guard coldCount > 0 else { return 0 }
        let cycles = max(1, Int(revisit) / max(1, interval))
        return (coldCount + cycles - 1) / cycles
    }

    /// The repositories to ask about this cycle: every hot one, then the idle ones that have gone
    /// longest without a visit (never visited first). At most `limit` in all; hot ones go first.
    public static func select(repos: [String], hot: Set<String>, lastPolled: [String: Date], interval: Int,
                              limit: Int) -> [String] {
        guard limit > 0 else { return [] }
        let hotLower = Set(hot.map { $0.lowercased() })
        let hotList = repos.filter { hotLower.contains($0.lowercased()) }
            .sorted { (lastPolled[$0] ?? .distantPast, $0) < (lastPolled[$1] ?? .distantPast, $1) }
        let cold = repos.filter { !hotLower.contains($0.lowercased()) }
            .sorted { (lastPolled[$0] ?? .distantPast, $0) < (lastPolled[$1] ?? .distantPast, $1) }
        let picked = Array(hotList.prefix(limit))
        let room = limit - picked.count
        let coldCount = min(room, coldPerCycle(coldCount: cold.count, interval: interval))
        return picked + cold.prefix(max(0, coldCount))
    }
}

// MARK: - Turning it off

extension GitHubQueueConfig {
    /// `RACKGLANCE_GITHUB_QUEUE=0` forces the queue off (debug and test builds next to the
    /// installed app); `=1` turns it on for that run without saving the setting.
    public static func isEnabled(configured: Bool, environment: [String: String]) -> Bool {
        switch environment["RACKGLANCE_GITHUB_QUEUE"] {
        case "0": false
        case "1": true
        default: configured
        }
    }
}
