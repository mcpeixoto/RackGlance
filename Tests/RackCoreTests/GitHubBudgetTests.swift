import Foundation
import Testing
@testable import RackCore

// MARK: - `gh api --include` parsing

private func response(_ text: String) -> GitHubResponse? { GitHubResponse.parse(Data(text.utf8)) }

private func fixture(_ name: String) throws -> Data {
    try Data(contentsOf: FixtureLoader.fixturesDirectory.appendingPathComponent("github").appendingPathComponent(name))
}

@Test func parses200WithETagRateHeadersAndBody() throws {
    let r = try #require(GitHubResponse.parse(try fixture("include-200.txt")))
    #expect(r.status == 200)
    #expect(r.isSuccess && !r.isNotModified && !r.isRateLimited && r.error == nil)
    #expect(r.etag?.hasPrefix("W/\"") == true)
    #expect(r.rateLimit == 5000)
    #expect(r.rateRemaining != nil)
    #expect(r.rateReset != nil)
    #expect(r.rateRemaining == 4957)
}

@Test func parses304WithEmptyBody() throws {
    let r = try #require(GitHubResponse.parse(try fixture("include-304.txt")))
    #expect(r.status == 304)
    #expect(r.isNotModified && r.error == nil)
    #expect(r.body.isEmpty)
    // GitHub answers a weak If-None-Match with the strong form of the same tag.
    #expect(r.etag == "\"07cfc406fa8605097289f297a5c11b58a65707516e5547cbbf84d5f9ca1a1da2\"")
    // The 304 carried the same remaining count as the request before it: it was not counted.
    #expect(r.rateRemaining == 4953)
}

@Test func liveFixturesMixLFStatusLineWithCRLFHeaders() throws {
    // gh 2.98 ends the status line with LF and every header with CRLF.
    let raw = try fixture("include-200.txt")
    #expect(raw.starts(with: Data("HTTP/2.0 200 OK\nAccess-Control-Allow-Origin: *\r\n".utf8)))
    let r = try #require(GitHubResponse.parse(raw))
    #expect(r.headers["access-control-allow-origin"] == "*")
    #expect(String(decoding: r.body, as: UTF8.self) == #"{"total_count":0,"workflow_runs":[]}"#)
    #expect(try GitHubQueueDecoder.runs(r.body).isEmpty)
}

@Test func parsesCRLFAndLFAlike() throws {
    let crlf = try #require(response("HTTP/2.0 200 OK\r\nEtag: \"abc\"\r\nX-Ratelimit-Remaining: 4999\r\n\r\n{\"a\":1}"))
    let lf = try #require(response("HTTP/2.0 200 OK\nEtag: \"abc\"\nX-Ratelimit-Remaining: 4999\n\n{\"a\":1}"))
    #expect(crlf == lf)
    #expect(crlf.etag == "\"abc\"")
    #expect(String(decoding: crlf.body, as: UTF8.self) == "{\"a\":1}")
    // A 304 may end right after its last header.
    let bare = try #require(response("HTTP/2.0 304 Not Modified\nEtag: \"abc\"\n"))
    #expect(bare.isNotModified && bare.body.isEmpty)
}

@Test func parses403PrimaryRateLimit() throws {
    let text = """
    HTTP/2.0 403 Forbidden
    Content-Type: application/json; charset=utf-8
    X-Ratelimit-Limit: 5000
    X-Ratelimit-Remaining: 0
    X-Ratelimit-Reset: 1795885382
    X-Ratelimit-Used: 5000

    {"message":"API rate limit exceeded for user ID 1.","documentation_url":"https://docs.github.com/rest/overview/rate-limits-for-the-rest-api","status":"403"}
    """
    let r = try #require(response(text))
    #expect(r.status == 403)
    #expect(r.isRateLimited)
    #expect(r.error == .rateLimited)
    #expect(r.rateRemaining == 0)
    #expect(r.rateReset == Date(timeIntervalSince1970: 1795885382))
    #expect(r.retryAfter == nil)
}

@Test func parses403SecondaryLimitWithRetryAfter() throws {
    let text = "HTTP/2.0 403 Forbidden\nRetry-After: 120\nX-Ratelimit-Remaining: 4000\n\n"
        + #"{"message":"You have exceeded a secondary rate limit. Please wait a few minutes before you try again."}"#
    let r = try #require(response(text))
    #expect(r.isRateLimited)
    #expect(r.retryAfter == 120)
    #expect(r.error == .rateLimited)
}

@Test func parses429() throws {
    let r = try #require(response("HTTP/2.0 429 Too Many Requests\nRetry-After: 30\n\n{\"message\":\"Too many\"}"))
    #expect(r.status == 429 && r.isRateLimited && r.retryAfter == 30)
}

@Test func plainForbiddenAndNotFoundAreNotRateLimits() throws {
    let forbidden = try #require(response("HTTP/2.0 403 Forbidden\nX-Ratelimit-Remaining: 4000\n\n{\"message\":\"Resource not accessible by integration\"}"))
    #expect(!forbidden.isRateLimited)
    #expect(forbidden.error == .http("Resource not accessible by integration (HTTP 403)"))
    let missing = try #require(response("HTTP/2.0 404 Not Found\n\n{\"message\":\"Not Found\"}"))
    #expect(missing.error == .http("Not Found (HTTP 404)"))
    let auth = try #require(response("HTTP/2.0 401 Unauthorized\n\n{\"message\":\"Bad credentials\"}"))
    #expect(auth.error == .notAuthenticated)
}

@Test func rejectsOutputThatIsNotAResponse() {
    #expect(response("") == nil)
    #expect(response("{\"workflow_runs\":[]}") == nil)
    #expect(response("gh: command not found\n\n") == nil)
}

@Test func conditionalArgumentsCarryTheETag() {
    let path = GitHubCLI.runsPath(repo: "acme/widgets")
    #expect(path == "repos/acme/widgets/actions/runs?status=queued&per_page=20")
    #expect(GitHubCLI.conditionalArguments(path: path, etag: nil) == ["api", "--include", path])
    #expect(GitHubCLI.conditionalArguments(path: path, etag: "W/\"x\"")
        == ["api", "--include", "-H", "If-None-Match: W/\"x\"", path])
    #expect(GitHubCLI.jobsPath(repo: "acme/widgets", runID: 7) == "repos/acme/widgets/actions/runs/7/jobs?filter=latest&per_page=50")
}

@Test func decodesRateLimitEndpoint() {
    let json = #"{"resources":{"core":{"limit":5000,"used":5000,"remaining":0,"reset":1795885382}},"rate":{"limit":5000,"remaining":0,"reset":1795885382,"used":5000}}"#
    let q = GitHubCLI.decodeRateLimit(Data(json.utf8))
    #expect(q?.limit == 5000)
    #expect(q?.remaining == 0)
    #expect(q?.reset == Date(timeIntervalSince1970: 1795885382))
    #expect(GitHubCLI.decodeRateLimit(Data("nope".utf8)) == nil)
}

// MARK: - Budget

private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
private func ok(remaining: Int? = nil, reset: Date? = nil) -> GitHubResponse {
    var h: [String: String] = [:]
    if let remaining { h["x-ratelimit-remaining"] = String(remaining) }
    if let reset { h["x-ratelimit-reset"] = String(Int(reset.timeIntervalSince1970)) }
    return GitHubResponse(status: 200, headers: h)
}

@Test func budgetCapsOwnSpendPerRollingHour() {
    var b = GitHubBudget(hourlyCap: 10, pauseBelow: 1500)
    #expect(b.state(at: t0) == .available(10))
    for i in 0..<10 { b.record(ok(), at: t0.addingTimeInterval(Double(i) * 60)) }
    let later = t0.addingTimeInterval(30 * 60)
    // Cap reached: paused until the first request leaves the window.
    #expect(b.state(at: later) == .ownCap(until: t0.addingTimeInterval(3600)))
    #expect(b.spentLastHour(at: later) == 10)
    // One request has aged out an hour after it was made.
    #expect(b.state(at: t0.addingTimeInterval(3600)) == .available(1))
    #expect(b.state(at: t0.addingTimeInterval(3600 + 9 * 60)) == .available(10))
}

@Test func notModifiedIsFree() {
    var b = GitHubBudget(hourlyCap: 5, pauseBelow: 1500)
    for _ in 0..<100 { b.record(GitHubResponse(status: 304), at: t0) }
    #expect(b.state(at: t0) == .available(5))
    #expect(b.spentLastHour(at: t0) == 0)
    b.recordUnknown(at: t0)
    #expect(b.state(at: t0) == .available(4))
}

@Test func budgetPausesBelowThresholdUntilReset() {
    var b = GitHubBudget()
    let reset = t0.addingTimeInterval(1200)
    b.record(ok(remaining: 1499, reset: reset), at: t0)
    #expect(b.state(at: t0.addingTimeInterval(1)) == .quotaLow(until: reset))
    #expect(b.state(at: reset.addingTimeInterval(-1)).pausedUntil == reset)
    // After the reset the quota is full again even though no new header has arrived.
    #expect(b.state(at: reset.addingTimeInterval(1)) == .available(GitHubBudget.defaultHourlyCap - 1))
}

@Test func budgetNeverSpendsBelowThreshold() {
    var b = GitHubBudget()
    b.recordQuota(remaining: 1520, reset: t0.addingTimeInterval(1800), at: t0)
    #expect(b.state(at: t0) == .available(20))
    b.recordQuota(remaining: 1500, reset: t0.addingTimeInterval(1800), at: t0)
    if case .available = b.state(at: t0) { Issue.record("must not spend at the threshold") }
}

@Test func exhaustedQuotaFromRateLimitEndpointPausesBeforeAnyCall() {
    var b = GitHubBudget()
    #expect(b.shouldCheckQuota(at: t0))
    let reset = t0.addingTimeInterval(400)
    b.recordQuota(remaining: 0, reset: reset, at: t0)
    #expect(b.state(at: t0) == .quotaLow(until: reset))
    #expect(!b.shouldCheckQuota(at: t0.addingTimeInterval(599)))
    #expect(b.shouldCheckQuota(at: t0.addingTimeInterval(600)))
}

@Test func retryAfterAndSecondaryLimitsBackOff() {
    var b = GitHubBudget()
    b.record(GitHubResponse(status: 403, headers: ["retry-after": "90"]), at: t0)
    #expect(b.state(at: t0.addingTimeInterval(10)) == .backingOff(until: t0.addingTimeInterval(90)))
    #expect(b.state(at: t0.addingTimeInterval(91)) == .available(GitHubBudget.defaultHourlyCap - 1))

    var c = GitHubBudget()
    c.record(GitHubResponse(status: 429), at: t0)
    #expect(c.state(at: t0) == .backingOff(until: t0.addingTimeInterval(60)))

    // A primary limit hit waits for the reset it names.
    var d = GitHubBudget()
    let reset = t0.addingTimeInterval(900)
    d.record(GitHubResponse(status: 403, headers: ["x-ratelimit-remaining": "0",
                                                   "x-ratelimit-reset": String(Int(reset.timeIntervalSince1970))]), at: t0)
    #expect(d.state(at: t0).pausedUntil == reset)
    #expect(d.state(at: reset.addingTimeInterval(1)) == .available(GitHubBudget.defaultHourlyCap - 1))
}

// MARK: - Schedule

private let sixty = (0..<60).map { "acme/repo\(String(format: "%02d", $0))" }

@Test func hotReposFromRunningFinishedAndQueued() {
    let running = [CIJob(runner: "r", elapsed: 5, repo: "Acme/Widgets", runID: "1", runNumber: "1", workflow: "CI",
                         job: "test", event: "push", ref: "main")]
    let finished = [
        CIFinishedJob(runner: "r", started: t0.addingTimeInterval(-3000), finished: t0.addingTimeInterval(-2000),
                      result: .succeeded, repo: "acme/gadgets", runID: "2", runNumber: "2", workflow: "CI", job: "t"),
        CIFinishedJob(runner: "r", started: t0.addingTimeInterval(-9000), finished: t0.addingTimeInterval(-8000),
                      result: .failed, repo: "acme/old", runID: "3", runNumber: "3", workflow: "CI", job: "t"),
    ]
    let hot = GitHubQueueSchedule.hotRepos(running: running, finished: finished, queuedLastCycle: ["acme/Queued"], now: t0)
    #expect(hot == ["acme/widgets", "acme/gadgets", "acme/queued"])
}

@Test func coldReposPerCycleCoverAllInFifteenMinutes() {
    #expect(GitHubQueueSchedule.coldPerCycle(coldCount: 60, interval: 120) == 9)  // 7 cycles of 120 s fit in 15 min
    #expect(GitHubQueueSchedule.coldPerCycle(coldCount: 60, interval: 60) == 4)
    #expect(GitHubQueueSchedule.coldPerCycle(coldCount: 3, interval: 120) == 1)
    #expect(GitHubQueueSchedule.coldPerCycle(coldCount: 0, interval: 120) == 0)
    #expect(GitHubQueueSchedule.coldPerCycle(coldCount: 5, interval: 3600) == 5)
}

@Test func hotEveryCycleColdRotated() {
    let hot: Set<String> = ["acme/repo07", "acme/repo42"]
    var lastPolled: [String: Date] = [:]
    var seenCold = Set<String>()
    let cycles = 7  // whole 120 s cycles in 15 min
    for cycle in 0..<cycles {
        let now = t0.addingTimeInterval(Double(cycle) * 120)
        let picked = GitHubQueueSchedule.select(repos: sixty, hot: hot, lastPolled: lastPolled, interval: 120, limit: 20)
        #expect(picked.contains("acme/repo07") && picked.contains("acme/repo42"))
        #expect(picked.count == 2 + 9)  // 58 idle repos over 7 cycles
        for r in picked { lastPolled[r] = now }
        seenCold.formUnion(picked.filter { !hot.contains($0) })
    }
    #expect(seenCold.count == 58)
}

@Test func selectionRespectsTheLimit() {
    let hot = Set(sixty.prefix(30))
    let picked = GitHubQueueSchedule.select(repos: sixty, hot: hot, lastPolled: [:], interval: 120, limit: 20)
    #expect(picked.count == 20)
    #expect(picked.allSatisfy { hot.contains($0) })
    #expect(GitHubQueueSchedule.select(repos: sixty, hot: [], lastPolled: [:], interval: 120, limit: 3).count == 3)
    #expect(GitHubQueueSchedule.select(repos: sixty, hot: hot, lastPolled: [:], interval: 120, limit: 0).isEmpty)
}

@Test func hotMatchIsCaseInsensitive() {
    let picked = GitHubQueueSchedule.select(repos: ["Acme/Widgets", "acme/b", "acme/c"], hot: ["acme/widgets"],
                                            lastPolled: ["acme/b": t0, "acme/c": t0], interval: 900, limit: 20)
    #expect(picked.first == "Acme/Widgets")
}

// MARK: - Config and switches

@Test func queueIntervalDefaultsAndClamps() throws {
    #expect(GitHubQueueConfig().intervalSeconds == 60)
    #expect(GitHubQueueConfig().pollInterval == 60)
    #expect(GitHubQueueConfig(enabled: true, intervalSeconds: 15).pollInterval == 60)
    #expect(GitHubQueueConfig(enabled: true, intervalSeconds: 300).pollInterval == 300)
    // A 0.3/0.4 config keeps its stored value and loads; only the poll clamps it.
    let old = try AppConfig.decode(Data(#"{"githubQueue":{"enabled":false,"intervalSeconds":15}}"#.utf8))
    #expect(old.githubQueue.intervalSeconds == 15)
    #expect(old.githubQueue.pollInterval == 60)
    let missing = try AppConfig.decode(Data(#"{"githubQueue":{"enabled":true}}"#.utf8))
    #expect(missing.githubQueue.pollInterval == 60)
}

@Test func environmentSwitchesTheQueue() {
    #expect(GitHubQueueConfig.isEnabled(configured: true, environment: ["RACKGLANCE_GITHUB_QUEUE": "0"]) == false)
    #expect(GitHubQueueConfig.isEnabled(configured: false, environment: ["RACKGLANCE_GITHUB_QUEUE": "1"]) == true)
    #expect(GitHubQueueConfig.isEnabled(configured: true, environment: [:]) == true)
    #expect(GitHubQueueConfig.isEnabled(configured: false, environment: ["RACKGLANCE_GITHUB_QUEUE": "yes"]) == false)
}

@Test func pausedSummaryAndClockTime() {
    #expect(CIText.summary(running: 1, queued: 2, oldestWait: nil, queuePaused: true) == "CI · 1 running · 2 queued · queue paused")
    #expect(CIText.summary(running: 1, queued: 0, oldestWait: nil, queuePaused: false) == "CI · 1 running · 0 queued")
    let utc = TimeZone(identifier: "UTC")!
    let reset = Date(timeIntervalSince1970: 1795885382)  // 2026-11-28 17:03:02 UTC
    #expect(Formatting.clockTime(reset, now: reset.addingTimeInterval(-600), timeZone: utc) == "17:03")
    #expect(Formatting.clockTime(reset, now: reset.addingTimeInterval(-86_400), timeZone: utc) == "Sat 17:03")
}

// MARK: - One poller per user

@Test func onlyOneHolderOfTheQueueLock() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("rackglance-lock-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: dir) }
    let path = dir.appendingPathComponent("github-queue.lock").path
    let first = try #require(ProcessLock.acquire(path: path))
    // flock is per open file description, so a second open in this process is refused like another process would be.
    #expect(ProcessLock.acquire(path: path) == nil)
    first.release()
    let again = ProcessLock.acquire(path: path)
    #expect(again != nil)
    again?.release()
}
