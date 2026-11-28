import Foundation
import RackCore
import Testing
@testable import RackSSH

private let testsDir = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
private let fakeSSH = testsDir.appendingPathComponent("fake-ssh.sh").path
private let vrserverFixture = testsDir.deletingLastPathComponent()
    .appendingPathComponent("Fixtures/vrserver/stream.txt").path

private func options(mode: String, configure: (inout SSHSessionOptions) -> Void = { _ in }) -> SSHSessionOptions {
    var opts = SSHSessionOptions()
    opts.sshPath = fakeSSH
    opts.environment = ["FAKE_SSH_MODE": mode, "FAKE_SSH_FIXTURE": vrserverFixture]
    opts.initialBackoff = 0.1
    opts.maxBackoff = 0.4
    configure(&opts)
    return opts
}

private func makeHost() -> HostConfig { HostConfig(name: "test", sshTarget: "nowhere.local") }

/// Drains a session's stream in the background so tests can poll what has arrived so far.
private actor Recorder {
    private(set) var events: [SessionEvent] = []
    private(set) var finished = false
    private var task: Task<Void, Never>?

    func start(_ stream: AsyncStream<SessionEvent>) {
        task = Task {
            for await event in stream { self.append(event) }
            self.markFinished()
        }
    }
    private func append(_ e: SessionEvent) { events.append(e) }
    private func markFinished() { finished = true }

    var states: [HostState] {
        events.compactMap { if case .state(let s) = $0 { s } else { nil } }
    }
    var snapshots: [Snapshot] {
        events.compactMap { if case .snapshot(let s) = $0 { s } else { nil } }
    }
    var errors: [String] {
        events.compactMap { if case .error(let s) = $0 { s } else { nil } }
    }
}

/// Polls until the condition holds; returns false on timeout so the #expect shows what was missing.
private func eventually(timeout: TimeInterval = 4, _ condition: () async -> Bool) async -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if await condition() { return true }
        try? await Task.sleep(for: .milliseconds(20))
    }
    return await condition()
}

private func isAlive(_ pid: Int32) -> Bool { kill(pid, 0) == 0 }

@Suite(.timeLimit(.minutes(1)))
struct SSHSessionTests {
    @Test func streamYieldsConnectingUpAndSnapshots() async {
        let session = SSHSession(host: makeHost(), options: options(mode: "stream"))
        let rec = Recorder()
        await rec.start(await session.events())

        #expect(await eventually { await rec.snapshots.count >= 3 })
        let states = await rec.states
        #expect(Array(states.prefix(2)) == [.connecting, .up])
        let snaps = await rec.snapshots
        #expect(snaps.count == 3)
        #expect(snaps.allSatisfy { $0.host?.hostname == "vrserver" })
        #expect(await rec.errors.isEmpty)
        await session.stop()
    }

    @Test func failReportsErrorAndRetriesWithBackoff() async {
        let session = SSHSession(host: makeHost(), options: options(mode: "fail"))
        let rec = Recorder()
        await rec.start(await session.events())

        // Three connection attempts prove the loop keeps retrying after failures.
        #expect(await eventually { await rec.states.filter { $0 == .connecting }.count >= 3 })
        let states = await rec.states
        #expect(states.contains(.unreachable))
        #expect(!states.contains(.up))
        let errors = await rec.errors
        #expect(errors.first?.contains("Could not resolve hostname") == true)
        await session.stop()
    }

    @Test func backoffGrowsBetweenAttempts() async {
        let session = SSHSession(host: makeHost(), options: options(mode: "fail") {
            $0.initialBackoff = 0.2
            $0.maxBackoff = 10
        })
        let rec = Recorder()
        await rec.start(await session.events())
        // Waits are 0.2 then 0.4: the third attempt cannot start before ~0.6 s.
        let start = Date()
        #expect(await eventually { await rec.states.filter { $0 == .connecting }.count >= 3 })
        #expect(Date().timeIntervalSince(start) >= 0.55)
        await session.stop()
    }

    @Test func hangTriggersStallTimeout() async {
        let session = SSHSession(host: makeHost(), options: options(mode: "hang") { $0.stallTimeout = 0.5 })
        let rec = Recorder()
        await rec.start(await session.events())

        #expect(await eventually { await rec.states.contains(.unreachable) })
        #expect(await rec.errors.isEmpty == false)
        await session.stop()
    }

    @Test func stopTerminatesChildAndFinishesStream() async throws {
        let session = SSHSession(host: makeHost(), options: options(mode: "hang"))
        let rec = Recorder()
        await rec.start(await session.events())

        #expect(await eventually { await session.currentPID != nil })
        let pid = try #require(await session.currentPID)
        #expect(isAlive(pid))

        await session.stop()
        #expect(await eventually { !isAlive(pid) })
        #expect(await eventually { await rec.finished })
        #expect(await rec.states.last == .paused)
    }

    @Test func pauseStopsReconnectingUntilResume() async throws {
        let session = SSHSession(host: makeHost(), options: options(mode: "hang"))
        let rec = Recorder()
        await rec.start(await session.events())

        #expect(await eventually { await session.currentPID != nil })
        let pid = try #require(await session.currentPID)

        await session.pause()
        #expect(await eventually { await rec.states.last == .paused })
        #expect(await eventually { !isAlive(pid) })
        let connectingAfterPause = await rec.states.filter { $0 == .connecting }.count
        try await Task.sleep(for: .milliseconds(500))
        #expect(await rec.states.filter { $0 == .connecting }.count == connectingAfterPause)
        #expect(await session.currentPID == nil)
        #expect(await rec.finished == false)

        await session.resume()
        #expect(await eventually { await rec.states.last == .connecting })
        #expect(await eventually { await session.currentPID != nil })
        let newPID = await session.currentPID
        #expect(newPID != pid)
        await session.stop()
        if let newPID { #expect(await eventually { !isAlive(newPID) }) }
    }

    @Test func missingExecutableReportsError() async {
        let session = SSHSession(host: makeHost(), options: options(mode: "fail") { $0.sshPath = "/nonexistent/ssh" })
        let rec = Recorder()
        await rec.start(await session.events())
        #expect(await eventually { await rec.errors.first?.contains("/nonexistent/ssh") == true })
        await session.stop()
    }
}
