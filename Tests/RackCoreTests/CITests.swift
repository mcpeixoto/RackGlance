import Foundation
import Testing
@testable import RackCore

// Sanitized from a real VRServer @@ci section: repo, runner and host names replaced.
private let ciFrame = """
@@begin 1795867583
@@runner
882364 /home/user/actions-runners/repos/widgets--2/bin/Runner.Listener
130 /home/user/actions-runners/repos/widgets--2/bin.2.338.2/Runner.Worker
@@ci
runner\tbuildbox-2\thttps://github.com/acme/widgets\t1\twidgets--2
runner\tbuildbox\thttps://github.com/acme/gadgets\t0
runner\torgbox\thttps://github.com/acme\t0
runner\t\thttps://github.com/acme/nameless\t0
job\tbuildbox-2\t130\tacme/widgets\t9100000408\t408\tCI\ttest\tpull_request\t12/merge
job\tbuildbox\tnot-a-number\tacme/gadgets\t1\t1\tCI\ttest\tpush\tmain
job\tbuildbox\t5\t\t\t\t\t\t\t
done\tbuildbox\t2026-11-28T15:27:01Z\t2026-11-28T15:27:28Z\tSucceeded\tacme/gadgets\t9100000169\t169\tCI\tlint
done\tbuildbox\t2026-11-28T14:57:13Z\t2026-11-28T15:10:29Z\tFailed\tacme/gadgets\t9100000168\t168\tCI\ttest
done\tbuildbox\t1795866000\t\t-\tacme/gadgets\t9100000167\t167\tCI\ttest
done\tbuildbox-2\t2026-11-28T14:00:00Z\t2026-11-28T14:00:10Z\tSkipped\tacme/widgets\t9100000100\t100\tRelease\tpublish
garbage line
@@end
"""

@Test func parsesCISection() throws {
    let snap = try #require(FrameParser.parse(ciFrame))
    let ci = try #require(snap.ci)
    #expect(ci.runners.count == 3)
    #expect(ci.runners[0] == CIRunner(name: "buildbox-2", gitHubURL: "https://github.com/acme/widgets", busy: true, directory: "widgets--2"))
    // Collectors before the directory field still parse.
    #expect(ci.runners[1].directory == "")
    #expect(ci.runners.map(\.repo) == ["acme/widgets", "acme/gadgets", nil])

    #expect(ci.running.count == 2)
    let job = ci.running[0]
    #expect(job == CIJob(runner: "buildbox-2", elapsed: 130, repo: "acme/widgets", runID: "9100000408", runNumber: "408",
                         workflow: "CI", job: "test", event: "pull_request", ref: "12/merge"))
    #expect(job.url?.absoluteString == "https://github.com/acme/widgets/actions/runs/9100000408")
    // A worker whose log is gone still counts as running, just without a link.
    #expect(ci.running[1].repo == "")
    #expect(ci.running[1].url == nil)

    #expect(ci.finished.map(\.result) == [.succeeded, .failed, .other("Unknown"), .other("Skipped")])
    #expect(ci.finished[0].duration == 27)
    #expect(ci.finished[1].duration.map { $0.rounded() } == 796)
    #expect(ci.finished[2].started == Date(timeIntervalSince1970: 1795866000))
    #expect(ci.finished[2].finished == nil)
    #expect(ci.finished[2].duration == nil)
    // The legacy section is untouched.
    #expect(snap.runners == [RunnerStatus(name: "widgets--2", busy: true, uptime: 882364)])
}

@Test func ciIsNilWhenSectionAbsentAndEmptyWhenEmpty() throws {
    let fast = try #require(FrameParser.parse("@@begin 1\n@@runner\n@@end"))
    #expect(fast.ci == nil)
    let empty = try #require(FrameParser.parse("@@begin 1\n@@ci\n@@end"))
    #expect(empty.ci == CIStatus())
}

@Test func realFixturesHaveNoCISection() throws {
    for host in FixtureLoader.hosts {
        #expect(try FixtureLoader.snapshots(host).allSatisfy { $0.ci == nil })
    }
}

@Test func jobResultsMapRunnerSpelling() {
    #expect(CIJobResult("Canceled") == .cancelled)
    #expect(CIJobResult("succeeded") == .succeeded)
    #expect(CIJobResult("Abandoned") == .other("Abandoned"))
    #expect(CIJobResult("").label == "Unknown")
}

@Test func gitHubURLs() {
    #expect(GitHubURL.repoSlug("https://github.com/acme/widgets") == "acme/widgets")
    #expect(GitHubURL.repoSlug("https://github.com/acme/widgets/") == "acme/widgets")
    #expect(GitHubURL.repoSlug("https://github.com/acme/widgets.git") == "acme/widgets")
    #expect(GitHubURL.repoSlug("https://github.com/acme") == nil)
    #expect(GitHubURL.repoSlug("https://github.com/acme/wid gets") == nil)
    #expect(GitHubURL.repoSlug("https://github.com/acme/../x") == nil)
    #expect(GitHubURL.repoSlug("https://ghe.example.com/acme/widgets") == nil)
    #expect(GitHubURL.orgName("https://github.com/acme") == "acme")
    #expect(GitHubURL.orgName("https://github.com/acme/widgets") == nil)
    #expect(GitHubURL.runURL(repo: "acme/widgets", runID: "12")?.absoluteString == "https://github.com/acme/widgets/actions/runs/12")
    #expect(GitHubURL.runURL(repo: "acme/widgets", runID: "12;rm") == nil)
    #expect(GitHubURL.runURL(repo: "acme", runID: "12") == nil)
}

// MARK: - Queue

private func fixture(_ name: String) throws -> Data {
    try Data(contentsOf: FixtureLoader.fixturesDirectory.appendingPathComponent("github").appendingPathComponent(name))
}

@Test func decodesQueuedRunsAndJobs() throws {
    let runs = try GitHubQueueDecoder.runs(fixture("runs-queued.json"))
    #expect(runs.map(\.id) == [9100000001])
    let run = try #require(runs.first)
    #expect(run.name == "CI")
    #expect(run.createdAt == GitHubDate.parse("2026-11-28T15:20:00Z"))

    let jobs = try GitHubQueueDecoder.queuedJobs(fixture("jobs-queued.json"), repo: "acme/widgets", run: run)
    #expect(jobs.map(\.job) == ["test (macos)", "deploy"])
    #expect(jobs[0] == CIQueuedJob(repo: "acme/widgets", runID: 9100000001, jobID: 5500000002, workflow: "CI",
                                   job: "test (macos)", labels: ["self-hosted", "buildbox", "linux"],
                                   queuedSince: GitHubDate.parse("2026-11-28T15:20:02Z"),
                                   url: URL(string: "https://github.com/acme/widgets/actions/runs/9100000001/job/5500000002")))
    // Missing fields fall back to the run's.
    #expect(jobs[1].queuedSince == run.createdAt)
    #expect(jobs[1].url == run.url)
    #expect(jobs[0].waiting(now: GitHubDate.parse("2026-11-28T15:25:02Z")!) == 300)
}

@Test func decoderRejectsNonAPIOutput() {
    #expect(throws: (any Error).self) { try GitHubQueueDecoder.runs(Data("{\"message\":\"Not Found\"}".utf8)) }
    #expect(throws: (any Error).self) { try GitHubQueueDecoder.runs(Data("not json".utf8)) }
}

@Test func fractionalDatesParse() {
    #expect(GitHubDate.parse("2026-11-28T15:20:02.500Z") != nil)
    #expect(GitHubDate.parse("") == nil)
    #expect(GitHubDate.parse("yesterday") == nil)
}

@Test func classifiesGhErrors() {
    #expect(GitHubCLIError.classify(status: 1, stderr: "gh: API rate limit exceeded for user ID 1. (HTTP 403)") == .rateLimited)
    #expect(GitHubCLIError.classify(status: 4, stderr: "To get started with GitHub CLI, please run:  gh auth login") == .notAuthenticated)
    #expect(GitHubCLIError.classify(status: 1, stderr: "gh: Not Found (HTTP 404)\n{}") == .http("gh: Not Found (HTTP 404)"))
    #expect(GitHubCLIError.classify(status: 2, stderr: "") == .failed("gh exited with status 2"))
}

@Test func locatesGhPreferringHomebrew() {
    let found = GitHubCLI.locate(path: "/usr/bin:/custom/bin") { $0 == "/custom/bin/gh" || $0 == "/usr/local/bin/gh" }
    #expect(found == "/usr/local/bin/gh")
    #expect(GitHubCLI.locate(path: "/usr/bin:/custom/bin") { $0 == "/custom/bin/gh" } == "/custom/bin/gh")
    #expect(GitHubCLI.locate(path: nil) { _ in false } == nil)
}

@Test func watchTargetsAreUniqueRepos() {
    let runners = [
        CIRunner(name: "a-1", gitHubURL: "https://github.com/acme/widgets", busy: false),
        CIRunner(name: "a-2", gitHubURL: "https://github.com/acme/widgets", busy: true),
        CIRunner(name: "b", gitHubURL: "https://github.com/acme/gadgets", busy: false),
        CIRunner(name: "c", gitHubURL: "https://github.com/acme", busy: false),
        CIRunner(name: "d", gitHubURL: "", busy: false),
    ]
    let targets = GitHubCLI.watchTargets(runners)
    #expect(targets.repos == ["acme/gadgets", "acme/widgets"])
    #expect(targets.orgs == ["acme"])
    #expect(GitHubCLI.runsArguments(repo: "acme/widgets") == ["api", "repos/acme/widgets/actions/runs?status=queued&per_page=20"])
    #expect(GitHubCLI.jobsArguments(repo: "acme/widgets", runID: 7) == ["api", "repos/acme/widgets/actions/runs/7/jobs?filter=latest&per_page=50"])
}

@Test func backoffDoublesAndCaps() {
    #expect(GitHubCLI.backoff(interval: 60, failures: 0) == 60)
    #expect(GitHubCLI.backoff(interval: 60, failures: 1) == 120)
    #expect(GitHubCLI.backoff(interval: 60, failures: 3) == 480)
    #expect(GitHubCLI.backoff(interval: 60, failures: 10) == 900)
    #expect(GitHubCLI.backoff(interval: 5, failures: 0) == 15)
    #expect(GitHubCLI.backoff(interval: 3600, failures: 2) == 3600)
}

@Test func likelyHostsFromLabels() {
    let hosts: [(name: String, runners: [String])] = [("BuildBox", ["buildbox-1", "buildbox-2"]), ("Other", ["other"])]
    #expect(CIEligibility.likelyHosts(labels: ["self-hosted", "buildbox"], hosts: hosts) == ["BuildBox"])
    #expect(CIEligibility.likelyHosts(labels: ["self-hosted", "other"], hosts: hosts) == ["Other"])
    #expect(CIEligibility.likelyHosts(labels: ["self-hosted", "linux"], hosts: hosts).isEmpty)
    #expect(CIEligibility.likelyHosts(labels: ["build"], hosts: hosts).isEmpty)
    #expect(CIEligibility.likelyHosts(labels: ["buildbox-2"], hosts: hosts) == ["BuildBox"])
}

@Test func ciSummaryText() {
    #expect(CIText.summary(running: 3, queued: 2, oldestWait: 240) == "CI · 3 running · 2 queued (oldest 4m)")
    #expect(CIText.summary(running: 0, queued: 0, oldestWait: nil) == "CI · 0 running · 0 queued")
    #expect(CIText.summary(running: 1, queued: nil, oldestWait: nil) == "CI · 1 running")
    #expect(CIText.waitLevel(60) == .normal)
    #expect(CIText.waitLevel(301) == .elevated)
    #expect(CIText.waitLevel(901) == .critical)
}

// MARK: - Config

@Test func oldConfigWithoutQueueKeyLoads() throws {
    let old = #"{"version":1,"hosts":[{"id":"8C1A6E2B-1B2C-4D5E-8F90-123456789ABC","name":"box","sshTarget":"box","interval":5,"slowEvery":6,"enabled":true}],"menuBarStyle":"dot"}"#
    let config = try AppConfig.decode(Data(old.utf8))
    #expect(config.hosts.count == 1)
    #expect(config.githubQueue == GitHubQueueConfig(enabled: false, intervalSeconds: 60))
}

@Test func queueConfigRoundTripsAndToleratesJunk() throws {
    var config = AppConfig()
    config.githubQueue = GitHubQueueConfig(enabled: true, intervalSeconds: 120)
    #expect(try AppConfig.decode(config.encode()).githubQueue == config.githubQueue)
    let partial = try AppConfig.decode(Data(#"{"githubQueue":{"enabled":true}}"#.utf8))
    #expect(partial.githubQueue == GitHubQueueConfig(enabled: true, intervalSeconds: 60))
    let junk = try AppConfig.decode(Data(#"{"githubQueue":"yes","hosts":[]}"#.utf8))
    #expect(junk.githubQueue == GitHubQueueConfig())
    #expect(GitHubQueueConfig(enabled: true, intervalSeconds: 1).effectiveInterval == 15)
}
