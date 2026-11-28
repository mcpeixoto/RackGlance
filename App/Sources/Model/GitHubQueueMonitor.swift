import Foundation
import Observation
import RackCore
import RackSSH

/// Polls GitHub for jobs waiting on a runner, through the user's own `gh` CLI. The app holds
/// no token: gh does the auth, as ssh does for hosts.
///
/// The poll spends the user's shared REST quota, so it is deliberately frugal: conditional
/// requests (a 304 is free), a hard cap on its own spend and a pause while the quota is low
/// (`GitHubBudget`), busy repositories every interval and idle ones a few at a time
/// (`GitHubQueueSchedule`), and one polling process per user (`ProcessLock`).
@MainActor @Observable
final class GitHubQueueMonitor {
    enum PauseReason: Equatable {
        case quotaLow, ownCap, backingOff
    }

    enum Status: Equatable {
        case off
        case starting
        case ghMissing
        case notLoggedIn
        case noRepos
        case otherInstance
        case paused(PauseReason, until: Date)
        case watching(repos: Int)
    }

    private(set) var status: Status = .off
    private(set) var queued: [CIQueuedJob] = []
    private(set) var lastPoll: Date?
    private(set) var lastError: String?
    private(set) var ghPath: String?
    /// Organisation runners whose queue is not polled (would need an org-wide scan).
    private(set) var unsupportedOrgs: [String] = []
    /// Counted requests in the last hour, and the cap, for the Settings line.
    private(set) var spentLastHour = 0
    var hourlyCap: Int { budget.hourlyCap }

    nonisolated static let maxConcurrent = 4

    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private let runners: @MainActor () -> [CIRunner]
    @ObservationIgnored private let ciActivity: @MainActor () -> (running: [CIJob], finished: [CIFinishedJob])
    @ObservationIgnored private let lockPath: String
    @ObservationIgnored private var lock: ProcessLock?
    @ObservationIgnored private var interval: Int
    // Kept across stop/start so toggling the setting cannot reset the spend.
    @ObservationIgnored private var budget = GitHubBudget()
    @ObservationIgnored private var cache: [String: Cached] = [:]
    @ObservationIgnored private var lastPolled: [String: Date] = [:]
    /// Last known queued jobs per repository; a repo skipped this cycle keeps its entry.
    @ObservationIgnored private var queuedByRepo: [String: [CIQueuedJob]] = [:]

    private struct Cached { var etag: String; var body: Data }

    init(interval: Int, lockPath: String, runners: @escaping @MainActor () -> [CIRunner],
         ciActivity: @escaping @MainActor () -> (running: [CIJob], finished: [CIFinishedJob])) {
        self.interval = interval
        self.lockPath = lockPath
        self.runners = runners
        self.ciActivity = ciActivity
    }

    var isRunning: Bool { task != nil }

    func start(interval: Int) {
        self.interval = interval
        guard task == nil else { return }
        status = .starting
        task = Task { [weak self] in
            var failures = 0
            var authChecked = false
            // Runner identities arrive with the first slow tick; give the hosts a moment.
            try? await Task.sleep(for: .seconds(2))
            while !Task.isCancelled {
                guard let self else { return }
                let wait = await self.poll(failures: &failures, authChecked: &authChecked)
                try? await Task.sleep(for: .seconds(wait))
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
        lock?.release()
        lock = nil
        status = .off
        queued = []
        queuedByRepo = [:]
        lastError = nil
    }

    /// One poll; returns the seconds to wait before the next.
    private func poll(failures: inout Int, authChecked: inout Bool) async -> Int {
        let base = max(GitHubQueueConfig.minimumInterval, interval)
        guard let gh = Self.locateGh() else {
            ghPath = nil
            status = .ghMissing
            queued = []
            return base
        }
        ghPath = gh
        // Another RackGlance (a dev build beside the installed one) already polls; look again
        // later in case it quits.
        if lock == nil { lock = ProcessLock.acquire(path: lockPath) }
        guard lock != nil else {
            status = .otherInstance
            queued = []
            return base
        }
        if !authChecked {
            let auth = await CommandRunner.run(gh, ["auth", "status"], environment: Self.environment, timeout: .seconds(20))
            // gh may check the token against the API; book it as a request to stay on the safe side.
            budget.recordUnknown(at: Date())
            guard auth.status == 0 else {
                status = .notLoggedIn
                queued = []
                return base
            }
            authChecked = true
        }
        if budget.shouldCheckQuota(at: Date()) {
            let r = await CommandRunner.run(gh, GitHubCLI.rateLimitArguments, environment: Self.environment,
                                            timeout: .seconds(20))
            if r.status == 0, let q = GitHubCLI.decodeRateLimit(r.stdout) {
                budget.recordQuota(remaining: q.remaining, reset: q.reset, at: Date())
            }
        }
        let targets = GitHubCLI.watchTargets(runners())
        unsupportedOrgs = targets.orgs
        guard !targets.repos.isEmpty else {
            status = .noRepos
            queued = []
            // Hosts may not have sent their first slow tick yet; look again soon.
            return 30
        }
        // Repositories no runner serves any more drop out.
        let watched = Set(targets.repos)
        queuedByRepo = queuedByRepo.filter { watched.contains($0.key) }

        let now = Date()
        let allowance: Int
        switch budget.state(at: now) {
        case .available(let n): allowance = n
        case .quotaLow(let until): return pause(.quotaLow, until: until, now: now)
        case .ownCap(let until): return pause(.ownCap, until: until, now: now)
        case .backingOff(let until): return pause(.backingOff, until: until, now: now)
        }
        status = .watching(repos: targets.repos.count)

        let activity = ciActivity()
        let hot = GitHubQueueSchedule.hotRepos(running: activity.running, finished: activity.finished,
                                               queuedLastCycle: Set(queuedByRepo.filter { !$0.value.isEmpty }.keys),
                                               now: now)
        let limit = min(allowance, GitHubQueueSchedule.maxPerCycle)
        let repos = GitHubQueueSchedule.select(repos: targets.repos, hot: hot, lastPolled: lastPolled,
                                               interval: base, limit: limit)
        var errors: [GitHubCLIError] = []
        var rateLimited = false

        // Runs: which polled repos have queued runs.
        var runs: [(repo: String, run: QueuedRun)] = []
        var polledOK: Set<String> = []
        let runsReplies = await fetch(repos.map { (key: $0, path: GitHubCLI.runsPath(repo: $0)) }, gh: gh)
        for (repo, reply) in runsReplies {
            lastPolled[repo] = now
            switch reply {
            case .body(let data):
                if let list = try? GitHubQueueDecoder.runs(data) {
                    runs += list.map { (repo, $0) }
                    polledOK.insert(repo)
                } else {
                    errors.append(.failed("Unexpected reply from the GitHub API"))
                }
            case .failed(let e):
                errors.append(e)
                if e == .rateLimited { rateLimited = true }
            }
        }

        // Jobs: one call per queued run, within what this cycle may still spend.
        var jobsByRepo: [String: [CIQueuedJob]] = [:]
        var jobsMissing: Set<String> = []
        let room: Int = {
            guard !rateLimited, case .available(let n) = budget.state(at: Date()) else { return 0 }
            return min(n, GitHubQueueSchedule.maxPerCycle - runsReplies.count)
        }()
        let jobCalls = Array(runs.prefix(max(0, room)))
        for skipped in runs.dropFirst(jobCalls.count) { jobsMissing.insert(skipped.repo) }
        let runByPath = Dictionary(jobCalls.map { (GitHubCLI.jobsPath(repo: $0.repo, runID: $0.run.id), $0) },
                                   uniquingKeysWith: { a, _ in a })
        let jobsReplies = await fetch(jobCalls.map { (key: GitHubCLI.jobsPath(repo: $0.repo, runID: $0.run.id),
                                                       path: GitHubCLI.jobsPath(repo: $0.repo, runID: $0.run.id)) },
                                      gh: gh)
        for (path, reply) in jobsReplies {
            guard let (repo, run) = runByPath[path] else { continue }
            switch reply {
            case .body(let data):
                if let list = try? GitHubQueueDecoder.queuedJobs(data, repo: repo, run: run) {
                    jobsByRepo[repo, default: []] += list
                } else {
                    errors.append(.failed("Unexpected reply from the GitHub API"))
                    jobsMissing.insert(repo)
                }
            case .failed(let e):
                errors.append(e)
                jobsMissing.insert(repo)
                if e == .rateLimited { rateLimited = true }
            }
        }
        // Drop cached job pages of runs that are no longer queued.
        let livePaths = Set(targets.repos.map { GitHubCLI.runsPath(repo: $0) })
            .union(runs.map { GitHubCLI.jobsPath(repo: $0.repo, runID: $0.run.id) })
        cache = cache.filter { livePaths.contains($0.key) }

        for repo in polledOK {
            let queuedRuns = Set(runs.filter { $0.repo == repo }.map(\.run.id))
            if jobsMissing.contains(repo) {
                // Jobs not fetched this cycle: keep what was known for runs still queued.
                let previous = (queuedByRepo[repo] ?? []).filter { queuedRuns.contains($0.runID) }
                let fresh = jobsByRepo[repo] ?? []
                let freshRuns = Set(fresh.map(\.runID))
                queuedByRepo[repo] = fresh + previous.filter { !freshRuns.contains($0.runID) }
            } else {
                queuedByRepo[repo] = jobsByRepo[repo] ?? []
            }
        }
        queued = queuedByRepo.values.flatMap { $0 }
            .sorted { ($0.queuedSince ?? .distantFuture) < ($1.queuedSince ?? .distantFuture) }
        lastPoll = Date()
        spentLastHour = budget.spentLastHour(at: Date())

        if let error = errors.first {
            lastError = error.message
            if error == .notAuthenticated {
                authChecked = false
                status = .notLoggedIn
            }
        } else {
            lastError = nil
        }
        let backingOff = rateLimited || (!errors.isEmpty && polledOK.isEmpty && !repos.isEmpty)
        failures = backingOff ? failures + 1 : 0
        var wait = GitHubCLI.backoff(interval: base, failures: failures)
        if let until = budget.state(at: Date()).pausedUntil {
            wait = max(wait, Int(until.timeIntervalSinceNow.rounded(.up)) + 1)
        }
        return wait
    }

    private func pause(_ reason: PauseReason, until: Date, now: Date) -> Int {
        status = .paused(reason, until: until)
        spentLastHour = budget.spentLastHour(at: now)
        // Wake at the reset, but re-read the free rate_limit endpoint at least every 10 minutes.
        let seconds = Int(until.timeIntervalSince(now).rounded(.up)) + 1
        return min(600, max(15, seconds))
    }

    // MARK: - gh calls

    private enum Reply {
        case body(Data)
        case failed(GitHubCLIError)
    }

    /// Runs the calls `maxConcurrent` at a time, stopping after a batch that hit a rate limit.
    /// Every reply is booked against the budget here, on the main actor.
    private func fetch(_ calls: [(key: String, path: String)], gh: String) async -> [(String, Reply)] {
        var replies: [(String, Reply)] = []
        var index = 0
        while index < calls.count {
            let batch = Array(calls[index..<min(calls.count, index + Self.maxConcurrent)])
            index += batch.count
            let etags = batch.map { cache[$0.path]?.etag }
            let results = await withTaskGroup(of: (Int, CommandResult).self) { group in
                for (i, call) in batch.enumerated() {
                    let args = GitHubCLI.conditionalArguments(path: call.path, etag: etags[i])
                    group.addTask { (i, await CommandRunner.run(gh, args, environment: Self.environment, timeout: .seconds(30))) }
                }
                var out: [(Int, CommandResult)] = []
                for await r in group { out.append(r) }
                return out.sorted { $0.0 < $1.0 }
            }
            var limited = false
            for (i, result) in results {
                let reply = interpret(result, path: batch[i].path)
                if case .failed(.rateLimited) = reply { limited = true }
                replies.append((batch[i].key, reply))
            }
            if limited { break }
        }
        return replies
    }

    private func interpret(_ r: CommandResult, path: String) -> Reply {
        let now = Date()
        if r.timedOut {
            budget.recordUnknown(at: now)
            return .failed(.failed("gh timed out"))
        }
        guard let response = GitHubResponse.parse(r.stdout) else {
            // gh failed before GitHub answered (offline, not logged in) or printed something else.
            budget.recordUnknown(at: now)
            return .failed(r.status == 0 ? .failed("Unexpected reply from the GitHub API")
                                         : GitHubCLIError.classify(status: r.status, stderr: r.stderr))
        }
        budget.record(response, at: now)
        if response.isNotModified {
            if let cached = cache[path] { return .body(cached.body) }
            return .failed(.failed("GitHub answered 304 with nothing cached"))
        }
        if let error = response.error { return .failed(error) }
        if let etag = response.etag { cache[path] = Cached(etag: etag, body: response.body) }
        return .body(response.body)
    }

    // MARK: - Environment

    nonisolated static var environment: [String: String] {
        let path = ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin"
        return ["PATH": "/opt/homebrew/bin:/usr/local/bin:" + path, "GH_PROMPT_DISABLED": "1",
                "GH_NO_UPDATE_NOTIFIER": "1", "NO_COLOR": "1"]
    }

    nonisolated static func locateGh() -> String? {
        GitHubCLI.locate(path: ProcessInfo.processInfo.environment["PATH"]) {
            FileManager.default.isExecutableFile(atPath: $0)
        }
    }
}

/// A running job together with the host it runs on.
struct HostCIJob: Identifiable {
    let hostID: UUID
    let hostName: String
    let job: CIJob
    /// When the frame carrying `job.elapsed` arrived.
    let receivedAt: Date
    var id: String { hostID.uuidString + "/" + job.id }

    func elapsed(now: Date) -> TimeInterval { job.elapsed + max(0, now.timeIntervalSince(receivedAt)) }
}
