import Foundation

/// The queue and job history of a ci-dispatcher (one daemon that hands GitHub Actions jobs to
/// several machines), as its `GET /ci` returns it. The collector fetches it on the machine the
/// dispatcher runs on; it covers every machine, monitored or not.
public struct CIDispatch: Hashable, Sendable, Decodable {
    public struct Machine: Hashable, Sendable, Decodable, Identifiable {
        public var name: String
        /// Jobs it may run at once; nil for a runner the dispatcher does not manage.
        public var cap: Int?
        public var online: Bool?
        public var id: String { name }
        public init(name: String, cap: Int? = nil, online: Bool? = nil) {
            self.name = name; self.cap = cap; self.online = online
        }
    }

    public struct Job: Hashable, Sendable, Decodable, Identifiable {
        public var id: Int
        public var repo: String
        public var runID: Int?
        public var workflow: String
        public var name: String
        public var branch: String
        public var labels: [String]
        public var conclusion: String?
        public var runner: String
        public var host: String?
        public var created: Date?
        public var started: Date?
        public var completed: Date?
        /// Median duration of this job's recent successful runs; nil until there are enough.
        public var typical: TimeInterval?

        private enum CodingKeys: String, CodingKey {
            case id, repo, workflow, name, branch, labels, conclusion, runner, host
            case runID = "run_id", created = "created_at", started = "started_at", completed = "completed_at"
            case typical = "typical_s"
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            func date(_ key: CodingKeys) -> Date? {
                (try? c.decodeIfPresent(Double.self, forKey: key)).flatMap { $0 }.map(Date.init(timeIntervalSince1970:))
            }
            func text(_ key: CodingKeys) -> String { (try? c.decodeIfPresent(String.self, forKey: key)).flatMap { $0 } ?? "" }
            id = try c.decode(Int.self, forKey: .id)
            repo = text(.repo); workflow = text(.workflow); name = text(.name); branch = text(.branch); runner = text(.runner)
            runID = (try? c.decodeIfPresent(Int.self, forKey: .runID)).flatMap { $0 }
            labels = (try? c.decodeIfPresent([String].self, forKey: .labels)).flatMap { $0 } ?? []
            let result = text(.conclusion), machine = text(.host)
            conclusion = result.isEmpty ? nil : result
            host = machine.isEmpty ? nil : machine
            created = date(.created); started = date(.started); completed = date(.completed)
            typical = (try? c.decodeIfPresent(Double.self, forKey: .typical)).flatMap { $0 }
        }

        public var repoName: String { repo.split(separator: "/").last.map(String.init) ?? repo }
        /// "CI › build", or whatever part of it is known.
        public var title: String {
            let parts = [workflow, name].filter { !$0.isEmpty }
            return parts.isEmpty ? "Job \(id)" : parts.joined(separator: " › ")
        }
        public var result: CIJobResult { CIJobResult(conclusion ?? "") }
        public var url: URL? { runID.flatMap { GitHubURL.runURL(repo: repo, runID: String($0)) } }
        public var duration: TimeInterval? {
            guard let started, let completed else { return nil }
            return max(0, completed.timeIntervalSince(started))
        }
        public func waiting(now: Date) -> TimeInterval? { created.map { max(0, now.timeIntervalSince($0)) } }
        public func elapsed(now: Date) -> TimeInterval? { started.map { max(0, now.timeIntervalSince($0)) } }

        /// Running at least twice as long as usual, and by more than two minutes: short jobs
        /// vary a lot without anything being wrong.
        public func isSlow(now: Date) -> Bool {
            guard let typical, let elapsed = elapsed(now: now) else { return false }
            return elapsed >= typical * 2 && elapsed - typical > 120
        }
    }

    public struct RepoQueue: Hashable, Sendable, Identifiable {
        public var repo: String
        /// Oldest first.
        public var jobs: [Job]
        public var id: String { repo }
        public var name: String { jobs.first?.repoName ?? repo }
        public func oldestWait(now: Date) -> TimeInterval? { jobs.compactMap { $0.waiting(now: now) }.max() }
    }

    public var now: Date
    public var hosts: [Machine]
    public var queue: [Job]
    public var running: [Job]
    public var recent: [Job]

    /// One odd job must not cost the whole view.
    private struct Lenient<T: Decodable & Sendable>: Decodable {
        let value: T?
        init(from decoder: Decoder) throws { value = try? T(from: decoder) }
    }
    private enum CodingKeys: String, CodingKey { case now, hosts, queue, running, recent }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        now = Date(timeIntervalSince1970: try c.decode(Double.self, forKey: .now))
        queue = try c.decode([Lenient<Job>].self, forKey: .queue).compactMap(\.value)
        running = try c.decode([Lenient<Job>].self, forKey: .running).compactMap(\.value)
        recent = try c.decode([Lenient<Job>].self, forKey: .recent).compactMap(\.value)
        hosts = ((try? c.decodeIfPresent([Lenient<Machine>].self, forKey: .hosts)).flatMap { $0 } ?? []).compactMap(\.value)
    }

    /// The dispatcher's clock now, so a skewed Mac clock does not distort waits.
    public func serverNow(_ localNow: Date, receivedAt: Date) -> Date {
        now.addingTimeInterval(max(0, localNow.timeIntervalSince(receivedAt)))
    }

    /// Most queued jobs first; equal counts by name so rows do not jump.
    public var queueByRepo: [RepoQueue] {
        Dictionary(grouping: queue, by: \.repo)
            .map { RepoQueue(repo: $0.key, jobs: $0.value.sorted { ($0.created ?? .distantPast, $0.id) < ($1.created ?? .distantPast, $1.id) }) }
            .sorted { $0.jobs.count != $1.jobs.count ? $0.jobs.count > $1.jobs.count : $0.repo < $1.repo }
    }

    /// The dispatcher's machines, then any other runner seen in a job ("mac-m4").
    public var machines: [Machine] {
        let known = Set(hosts.map(\.name))
        let others = Set((running + recent).compactMap(\.host)).subtracting(known)
        return hosts + others.sorted().map { Machine(name: $0) }
    }

    /// Longest running first.
    public func running(on machine: String) -> [Job] {
        running.filter { $0.host == machine }.sorted { ($0.started ?? .distantFuture, $0.id) < ($1.started ?? .distantFuture, $1.id) }
    }

    /// Newest first.
    public func recent(on machine: String) -> [Job] {
        recent.filter { $0.host == machine }.sorted { ($0.completed ?? .distantPast, $0.id) > ($1.completed ?? .distantPast, $1.id) }
    }

    /// The machine a monitored host is: "Steam Deck" or deck@steamdeck.local is "steamdeck".
    public func machine(hostName: String, sshTarget: String) -> Machine? {
        func key(_ s: String) -> String { String(s.lowercased().filter { $0.isLetter || $0.isNumber }) }
        let address = sshTarget.split(separator: "@").last.map(String.init) ?? sshTarget
        let firstLabel = address.split(separator: ".").first.map(String.init) ?? address
        let wanted = [hostName, address, firstLabel].map(key).filter { !$0.isEmpty }
        return machines.first { wanted.contains(key($0.name)) }
    }

    /// One machine's jobs in the shape the Runners tab shows.
    public func status(on machine: String, runners: [CIRunner]) -> CIStatus {
        CIStatus(
            runners: runners,
            running: running(on: machine).map {
                CIJob(runner: $0.runner, elapsed: $0.elapsed(now: now) ?? 0, repo: $0.repo, runID: $0.runID.map(String.init) ?? "",
                      runNumber: "", workflow: $0.workflow, job: $0.name, event: "", ref: $0.branch)
            },
            finished: recent(on: machine).map {
                CIFinishedJob(runner: $0.runner, started: $0.started, finished: $0.completed, result: $0.result, repo: $0.repo,
                              runID: $0.runID.map(String.init) ?? "", runNumber: "", workflow: $0.workflow, job: $0.name)
            })
    }
}

extension FrameParser {
    /// The @@dispatch section is one line of JSON; nil when the dispatcher did not answer.
    static func parseDispatch(_ lines: [Substring]) -> CIDispatch? {
        guard let line = lines.first(where: { $0.hasPrefix("{") }) else { return nil }
        return try? JSONDecoder().decode(CIDispatch.self, from: Data(line.utf8))
    }
}

/// PATH for the ssh child. An app opened from Finder gets only the system directories, so a
/// `ProxyCommand` that calls a Homebrew tool (cloudflared) would fail with "not found".
public enum ToolPath {
    static let extra = ["/opt/homebrew/bin", "/usr/local/bin"]
    public static func extended(_ path: String?) -> String {
        let current = (path ?? "/usr/bin:/bin:/usr/sbin:/sbin").split(separator: ":").map(String.init)
        return (current + extra.filter { !current.contains($0) }).joined(separator: ":")
    }
}
