import Foundation

// MARK: - From the collector's @@ci section

/// A self-hosted runner as its `.runner` file describes it.
public struct CIRunner: Hashable, Sendable {
    /// `agentName` from `.runner`, the name GitHub shows ("vrserver-2").
    public var name: String
    /// Repository or organisation the runner is registered to; empty when `.runner` was unreadable.
    public var gitHubURL: String
    public var busy: Bool
    /// Runner directory name, the same name the @@runner section reports ("widgets--2").
    public var directory: String
    public init(name: String, gitHubURL: String, busy: Bool, directory: String = "") {
        self.name = name; self.gitHubURL = gitHubURL; self.busy = busy; self.directory = directory
    }

    /// "owner/repo" for a repository-level runner; nil for an organisation runner.
    public var repo: String? { GitHubURL.repoSlug(gitHubURL) }
}

/// A job a runner on this host is executing right now.
public struct CIJob: Hashable, Sendable, Identifiable {
    public var runner: String
    /// Seconds since the Runner.Worker process started, at the time of the frame.
    public var elapsed: TimeInterval
    public var repo: String
    public var runID: String
    public var runNumber: String
    public var workflow: String
    public var job: String
    public var event: String
    public var ref: String
    public init(runner: String, elapsed: TimeInterval, repo: String, runID: String, runNumber: String,
                workflow: String, job: String, event: String, ref: String) {
        self.runner = runner; self.elapsed = elapsed; self.repo = repo; self.runID = runID; self.runNumber = runNumber
        self.workflow = workflow; self.job = job; self.event = event; self.ref = ref
    }
    public var id: String { runner + "/" + runID }
    public var url: URL? { GitHubURL.runURL(repo: repo, runID: runID) }
}

public enum CIJobResult: Hashable, Sendable {
    case succeeded, failed, cancelled
    case other(String)

    /// The runner writes "Succeeded", "Failed", "Canceled" (one l); anything else is kept as is.
    public init(_ raw: String) {
        switch raw.lowercased() {
        case "succeeded", "success": self = .succeeded
        case "failed", "failure", "timed_out": self = .failed
        case "canceled", "cancelled": self = .cancelled
        case "", "-": self = .other("Unknown")
        default: self = .other(raw)
        }
    }

    public var label: String {
        switch self {
        case .succeeded: "Succeeded"
        case .failed: "Failed"
        case .cancelled: "Cancelled"
        case .other(let raw): raw
        }
    }
}

/// A job a runner on this host finished recently.
public struct CIFinishedJob: Hashable, Sendable, Identifiable {
    public var runner: String
    public var started: Date?
    public var finished: Date?
    public var result: CIJobResult
    public var repo: String
    public var runID: String
    public var runNumber: String
    public var workflow: String
    public var job: String
    public init(runner: String, started: Date?, finished: Date?, result: CIJobResult, repo: String, runID: String,
                runNumber: String, workflow: String, job: String) {
        self.runner = runner; self.started = started; self.finished = finished; self.result = result; self.repo = repo
        self.runID = runID; self.runNumber = runNumber; self.workflow = workflow; self.job = job
    }
    public var id: String { [runner, runID, job, started.map { String($0.timeIntervalSince1970) } ?? ""].joined(separator: "/") }
    public var duration: TimeInterval? {
        guard let started, let finished else { return nil }
        let d = finished.timeIntervalSince(started)
        return d >= 0 ? d : nil
    }
    public var url: URL? { GitHubURL.runURL(repo: repo, runID: runID) }
}

/// Everything one @@ci section reported. Present only on slow ticks of hosts with runners.
public struct CIStatus: Hashable, Sendable {
    public var runners: [CIRunner]
    public var running: [CIJob]
    public var finished: [CIFinishedJob]
    public init(runners: [CIRunner] = [], running: [CIJob] = [], finished: [CIFinishedJob] = []) {
        self.runners = runners; self.running = running; self.finished = finished
    }
}

extension FrameParser {
    static func parseCI(_ lines: [Substring]) -> CIStatus {
        var status = CIStatus()
        for line in lines {
            // Empty fields are meaningful here (an unknown ref), so keep them.
            let f = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard let kind = f.first else { continue }
            func at(_ i: Int) -> String { i < f.count ? f[i].trimmingCharacters(in: .whitespaces) : "" }
            switch kind {
            case "runner" where f.count >= 4 && !at(1).isEmpty:
                status.runners.append(CIRunner(name: at(1), gitHubURL: at(2), busy: at(3) == "1", directory: at(4)))
            case "job" where f.count >= 3 && !at(1).isEmpty:
                guard let elapsed = Double(at(2)), elapsed.isFinite, elapsed >= 0 else { continue }
                status.running.append(CIJob(runner: at(1), elapsed: elapsed, repo: at(3), runID: at(4), runNumber: at(5),
                                            workflow: at(6), job: at(7), event: at(8), ref: at(9)))
            case "done" where f.count >= 5 && !at(1).isEmpty:
                status.finished.append(CIFinishedJob(runner: at(1), started: parseISODate(at(2)), finished: parseISODate(at(3)),
                                                     result: CIJobResult(at(4)), repo: at(5), runID: at(6),
                                                     runNumber: at(7), workflow: at(8), job: at(9)))
            default:
                continue
            }
        }
        return status
    }

    /// "2026-11-28T15:15:44Z", or a plain epoch for collectors that send one.
    static func parseISODate(_ text: String) -> Date? {
        if let epoch = Double(text), epoch.isFinite, epoch > 0 { return Date(timeIntervalSince1970: epoch) }
        return GitHubDate.parse(text)
    }
}

// MARK: - GitHub URLs and dates

public enum GitHubURL {
    /// "https://github.com/acme/widgets" -> "acme/widgets"; an org URL or anything else -> nil.
    public static func repoSlug(_ url: String) -> String? {
        var s = url.trimmingCharacters(in: .whitespaces)
        for prefix in ["https://github.com/", "http://github.com/"] where s.hasPrefix(prefix) {
            s = String(s.dropFirst(prefix.count))
            if s.hasSuffix("/") { s.removeLast() }
            if s.hasSuffix(".git") { s.removeLast(4) }
            let parts = s.split(separator: "/", omittingEmptySubsequences: false)
            guard parts.count == 2, parts.allSatisfy({ !$0.isEmpty && isSlugPart($0) }) else { return nil }
            return s
        }
        return nil
    }

    /// "https://github.com/acme" -> "acme" when the runner is registered to an organisation.
    public static func orgName(_ url: String) -> String? {
        var s = url.trimmingCharacters(in: .whitespaces)
        guard s.hasPrefix("https://github.com/") else { return nil }
        s = String(s.dropFirst("https://github.com/".count))
        if s.hasSuffix("/") { s.removeLast() }
        guard !s.isEmpty, !s.contains("/"), isSlugPart(Substring(s)) else { return nil }
        return s
    }

    public static func runURL(repo: String, runID: String) -> URL? {
        guard isRepoSlug(repo), !runID.isEmpty, runID.allSatisfy(\.isNumber) else { return nil }
        return URL(string: "https://github.com/\(repo)/actions/runs/\(runID)")
    }

    public static func isRepoSlug(_ s: String) -> Bool {
        let parts = s.split(separator: "/", omittingEmptySubsequences: false)
        return parts.count == 2 && parts.allSatisfy { !$0.isEmpty && isSlugPart($0) }
    }

    /// Owner and repository names are ASCII letters, digits, '-', '_' and '.'. Checking keeps a
    /// value from a host out of the gh command line as anything but a plain path segment.
    static func isSlugPart(_ s: Substring) -> Bool {
        s != "." && s != ".." && s.unicodeScalars.allSatisfy {
            ("a"..."z").contains($0) || ("A"..."Z").contains($0) || ("0"..."9").contains($0) || $0 == "-" || $0 == "_" || $0 == "."
        }
    }
}

public enum GitHubDate {
    public static func parse(_ text: String) -> Date? {
        guard !text.isEmpty else { return nil }
        let plain = ISO8601DateFormatter()
        if let d = plain.date(from: text) { return d }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: text)
    }
}

// MARK: - GitHub queue (REST API through the user's gh CLI)

/// A job GitHub has queued and no runner has picked up yet.
public struct CIQueuedJob: Hashable, Sendable, Identifiable {
    public var repo: String
    public var runID: Int
    public var jobID: Int
    /// The run's name, which is the workflow name unless `run-name` overrides it.
    public var workflow: String
    public var job: String
    public var labels: [String]
    public var queuedSince: Date?
    public var url: URL?
    public init(repo: String, runID: Int, jobID: Int, workflow: String, job: String, labels: [String],
                queuedSince: Date?, url: URL?) {
        self.repo = repo; self.runID = runID; self.jobID = jobID; self.workflow = workflow; self.job = job
        self.labels = labels; self.queuedSince = queuedSince; self.url = url
    }
    public var id: Int { jobID }

    public func waiting(now: Date) -> TimeInterval? {
        queuedSince.map { max(0, now.timeIntervalSince($0)) }
    }
}

public struct QueuedRun: Hashable, Sendable {
    public var id: Int
    public var name: String
    public var url: URL?
    public var createdAt: Date?
}

public enum GitHubQueueDecoder {
    private struct RunsPage: Decodable {
        struct Run: Decodable {
            let id: Int
            let name: String?
            let display_title: String?
            let status: String?
            let html_url: String?
            let created_at: String?
        }
        let workflow_runs: [Run]
    }

    private struct JobsPage: Decodable {
        struct Job: Decodable {
            let id: Int
            let run_id: Int?
            let name: String?
            let status: String?
            let labels: [String]?
            let html_url: String?
            let created_at: String?
            let started_at: String?
        }
        let jobs: [Job]
    }

    /// `repos/<r>/actions/runs?status=queued`. Runs listed under another status are dropped.
    public static func runs(_ data: Data) throws -> [QueuedRun] {
        try JSONDecoder().decode(RunsPage.self, from: data).workflow_runs
            .filter { $0.status == nil || $0.status == "queued" }
            .map { QueuedRun(id: $0.id, name: $0.name ?? $0.display_title ?? "Workflow",
                             url: $0.html_url.flatMap(URL.init(string:)), createdAt: $0.created_at.flatMap(GitHubDate.parse)) }
    }

    /// `repos/<r>/actions/runs/<id>/jobs`: only the jobs still waiting for a runner.
    public static func queuedJobs(_ data: Data, repo: String, run: QueuedRun) throws -> [CIQueuedJob] {
        try JSONDecoder().decode(JobsPage.self, from: data).jobs
            .filter { $0.status == "queued" }
            .map { job in
                CIQueuedJob(repo: repo, runID: job.run_id ?? run.id, jobID: job.id, workflow: run.name,
                            job: job.name ?? "Job", labels: job.labels ?? [],
                            // A job's created_at is when it became queued; started_at is set too early on some.
                            queuedSince: job.created_at.flatMap(GitHubDate.parse) ?? run.createdAt,
                            url: job.html_url.flatMap(URL.init(string:)) ?? run.url)
            }
    }
}

/// What the gh CLI said, turned into something the Settings line can show.
public enum GitHubCLIError: Error, Equatable, Sendable {
    case notInstalled
    case notAuthenticated
    case rateLimited
    case http(String)
    case failed(String)

    public var message: String {
        switch self {
        case .notInstalled: "gh not found. Install it with `brew install gh`."
        case .notAuthenticated: "gh is not logged in. Run `gh auth login` in Terminal."
        case .rateLimited: "GitHub API rate limit reached; retrying later."
        case .http(let text): text
        case .failed(let text): text
        }
    }

    /// Classifies a failed `gh api` call from its stderr.
    public static func classify(status: Int32, stderr: String) -> GitHubCLIError {
        let lower = stderr.lowercased()
        if lower.contains("rate limit") { return .rateLimited }
        if lower.contains("gh auth login") || lower.contains("http 401") || lower.contains("authentication") {
            return .notAuthenticated
        }
        let line = stderr.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty } ?? "gh exited with status \(status)"
        if lower.contains("http ") { return .http(line) }
        return .failed(line)
    }
}

public enum GitHubCLI {
    public static let candidatePaths = ["/opt/homebrew/bin/gh", "/usr/local/bin/gh"]

    /// GUI apps start with a minimal PATH, so the Homebrew locations are tried before $PATH.
    public static func locate(path: String?, isExecutable: (String) -> Bool) -> String? {
        let fromPath = (path ?? "").split(separator: ":").map { String($0) + "/gh" }
        return (candidatePaths + fromPath).first(where: isExecutable)
    }

    /// Repositories worth asking about: those runners are registered to. Organisation runners
    /// are reported separately because their queue would need an org-wide scan.
    public static func watchTargets(_ runners: [CIRunner]) -> (repos: [String], orgs: [String]) {
        var repos = Set<String>(), orgs = Set<String>()
        for r in runners {
            if let slug = r.repo { repos.insert(slug) } else if let org = GitHubURL.orgName(r.gitHubURL) { orgs.insert(org) }
        }
        return (repos.sorted(), orgs.sorted())
    }

    public static func runsArguments(repo: String) -> [String] {
        ["api", "repos/\(repo)/actions/runs?status=queued&per_page=20"]
    }

    public static func jobsArguments(repo: String, runID: Int) -> [String] {
        ["api", "repos/\(repo)/actions/runs/\(runID)/jobs?filter=latest&per_page=50"]
    }

    /// Seconds to wait after `failures` consecutive failed polls: the interval, doubled per
    /// failure, capped at 15 minutes.
    public static func backoff(interval: Int, failures: Int) -> Int {
        let base = max(15, interval)
        guard failures > 0 else { return base }
        return max(base, min(900, base << min(failures, 6)))
    }
}

// MARK: - Matching queued jobs to hosts

public enum CIEligibility {
    /// Hosts a queued job will probably land on: a label equals the host name, or a runner
    /// name on that host starts with a label ("vrserver" matches runner "vrserver-2").
    /// Case-insensitive. The default labels every runner has are ignored.
    public static func likelyHosts(labels: [String], hosts: [(name: String, runners: [String])]) -> [String] {
        let generic: Set<String> = ["self-hosted", "linux", "x64", "arm64", "arm", "macos", "windows"]
        let wanted = labels.map { $0.lowercased() }.filter { !generic.contains($0) && !$0.isEmpty }
        guard !wanted.isEmpty else { return [] }
        return hosts.filter { host in
            let name = host.name.lowercased()
            let runners = host.runners.map { $0.lowercased() }
            return wanted.contains { label in label == name || runners.contains { $0 == label || $0.hasPrefix(label + "-") } }
        }.map(\.name)
    }
}

// MARK: - Popover summary

public enum CIText {
    /// "CI · 3 running · 2 queued (oldest 4m)".
    public static func summary(running: Int, queued: Int?, oldestWait: TimeInterval?) -> String {
        var parts = ["CI", "\(running) running"]
        if let queued {
            var q = "\(queued) queued"
            if queued > 0, let oldestWait { q += " (oldest \(Formatting.uptime(oldestWait)))" }
            parts.append(q)
        }
        return parts.joined(separator: " · ")
    }

    /// The same line while the queue poll is paused: the last known count, marked as such.
    /// "CI · 3 running · 2 queued · queue paused".
    public static func summary(running: Int, queued: Int?, oldestWait: TimeInterval?, queuePaused: Bool) -> String {
        let line = summary(running: running, queued: queued, oldestWait: oldestWait)
        return queuePaused ? line + " · queue paused" : line
    }

    /// Queue waits above 5 minutes warn, above 15 are critical.
    public static func waitLevel(_ seconds: TimeInterval) -> UsageLevel {
        if seconds > 15 * 60 { return .critical }
        if seconds > 5 * 60 { return .elevated }
        return .normal
    }
}
