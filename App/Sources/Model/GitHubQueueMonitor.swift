import Foundation
import Observation
import RackCore
import RackSSH

/// Polls GitHub for jobs waiting on a runner, through the user's own `gh` CLI. The app holds
/// no token: gh does the auth, as ssh does for hosts.
@MainActor @Observable
final class GitHubQueueMonitor {
    enum Status: Equatable {
        case off
        case starting
        case ghMissing
        case notLoggedIn
        case noRepos
        case watching(repos: Int)
    }

    private(set) var status: Status = .off
    private(set) var queued: [CIQueuedJob] = []
    private(set) var lastPoll: Date?
    private(set) var lastError: String?
    private(set) var ghPath: String?
    /// Organisation runners whose queue is not polled (would need an org-wide scan).
    private(set) var unsupportedOrgs: [String] = []

    nonisolated static let maxConcurrent = 4

    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private let runners: @MainActor () -> [CIRunner]
    @ObservationIgnored private var interval: Int

    init(interval: Int, runners: @escaping @MainActor () -> [CIRunner]) {
        self.interval = interval
        self.runners = runners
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
        status = .off
        queued = []
        lastError = nil
    }

    /// One poll; returns the seconds to wait before the next.
    private func poll(failures: inout Int, authChecked: inout Bool) async -> Int {
        let base = max(15, interval)
        guard let gh = Self.locateGh() else {
            ghPath = nil
            status = .ghMissing
            queued = []
            return base
        }
        ghPath = gh
        if !authChecked {
            let auth = await CommandRunner.run(gh, ["auth", "status"], environment: Self.environment, timeout: .seconds(20))
            guard auth.status == 0 else {
                status = .notLoggedIn
                queued = []
                return base
            }
            authChecked = true
        }
        let targets = GitHubCLI.watchTargets(runners())
        unsupportedOrgs = targets.orgs
        guard !targets.repos.isEmpty else {
            status = .noRepos
            queued = []
            // Hosts may not have sent their first slow tick yet; look again soon.
            return min(base, 30)
        }
        status = .watching(repos: targets.repos.count)

        let result = await Self.fetch(gh: gh, repos: targets.repos)
        lastPoll = Date()
        if let error = result.errors.first {
            lastError = error.message
            if error == .notAuthenticated {
                authChecked = false
                status = .notLoggedIn
            }
        } else {
            lastError = nil
        }
        // Keep what did load: one private repo returning 404 must not hide the others.
        if result.errors.count < targets.repos.count || result.errors.isEmpty {
            queued = result.jobs.sorted { ($0.queuedSince ?? .distantFuture) < ($1.queuedSince ?? .distantFuture) }
        }
        let backingOff = result.errors.contains(.rateLimited) || (!result.errors.isEmpty && result.jobs.isEmpty
            && result.errors.count >= targets.repos.count)
        failures = backingOff ? failures + 1 : 0
        return GitHubCLI.backoff(interval: interval, failures: failures)
    }

    // MARK: - gh calls (off the main actor)

    private struct FetchResult: Sendable {
        var jobs: [CIQueuedJob] = []
        var errors: [GitHubCLIError] = []
    }

    private enum Call: Sendable {
        case runs(repo: String)
        case jobs(repo: String, run: QueuedRun)
    }

    private enum Outcome: Sendable {
        case runs(repo: String, [QueuedRun])
        case jobs([CIQueuedJob])
        case failed(GitHubCLIError)
    }

    nonisolated private static func fetch(gh: String, repos: [String]) async -> FetchResult {
        var result = FetchResult()
        var runs: [(String, QueuedRun)] = []
        for outcome in await runLimited(repos.map { Call.runs(repo: $0) }, gh: gh) {
            switch outcome {
            case .runs(let repo, let list): runs += list.map { (repo, $0) }
            case .failed(let e): result.errors.append(e)
            case .jobs: break
            }
        }
        for outcome in await runLimited(runs.map { Call.jobs(repo: $0.0, run: $0.1) }, gh: gh) {
            switch outcome {
            case .jobs(let list): result.jobs += list
            case .failed(let e): result.errors.append(e)
            case .runs: break
            }
        }
        return result
    }

    /// At most `maxConcurrent` gh processes at once.
    nonisolated private static func runLimited(_ calls: [Call], gh: String) async -> [Outcome] {
        await withTaskGroup(of: Outcome.self) { group in
            var outcomes: [Outcome] = []
            var iterator = calls.makeIterator()
            for _ in 0..<maxConcurrent {
                guard let call = iterator.next() else { break }
                group.addTask { await perform(call, gh: gh) }
            }
            while let outcome = await group.next() {
                outcomes.append(outcome)
                if let call = iterator.next() { group.addTask { await perform(call, gh: gh) } }
            }
            return outcomes
        }
    }

    nonisolated private static func perform(_ call: Call, gh: String) async -> Outcome {
        let args: [String]
        switch call {
        case .runs(let repo): args = GitHubCLI.runsArguments(repo: repo)
        case .jobs(let repo, let run): args = GitHubCLI.jobsArguments(repo: repo, runID: run.id)
        }
        let r = await CommandRunner.run(gh, args, environment: environment, timeout: .seconds(30))
        if r.timedOut { return .failed(.failed("gh timed out")) }
        guard r.status == 0 else { return .failed(GitHubCLIError.classify(status: r.status, stderr: r.stderr)) }
        do {
            switch call {
            case .runs(let repo): return .runs(repo: repo, try GitHubQueueDecoder.runs(r.stdout))
            case .jobs(let repo, let run): return .jobs(try GitHubQueueDecoder.queuedJobs(r.stdout, repo: repo, run: run))
            }
        } catch {
            return .failed(.failed("Unexpected reply from the GitHub API"))
        }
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
