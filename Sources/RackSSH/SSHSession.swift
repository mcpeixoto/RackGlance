import Foundation
import RackCore

public enum SessionEvent: Sendable {
    case state(HostState)
    case snapshot(Snapshot)
    case error(String)     // human-readable, from ssh stderr or exit status, e.g. "ssh: Could not resolve hostname steamdeck.local"
}

public struct SSHSessionOptions: Sendable {
    public var sshPath: String = "/usr/bin/ssh"
    public var extraArguments: [String] = []
    /// Reconnect backoff: 2, 4, 8 ... capped at maxBackoff seconds; resets after a frame is received.
    public var initialBackoff: TimeInterval = 2
    public var maxBackoff: TimeInterval = 60
    /// No frame for this long while "up" → kill process, report unreachable, reconnect. Default: 3 * interval + 20.
    public var stallTimeout: TimeInterval? = nil
    /// Merged over the current process environment for the ssh child.
    public var environment: [String: String]? = nil
    public init() {}
}

/// One long-lived `ssh host sh -s` per host: the collector script streams frames on stdout for
/// as long as the connection lives, so there is no per-sample connection cost.
public actor SSHSession {
    private let host: HostConfig
    private let options: SSHSessionOptions

    private var continuation: AsyncStream<SessionEvent>.Continuation?
    private var loopTask: Task<Void, Never>?
    private var runner: ProcessRunner?
    /// Bumped on every pause/stop/restart so a loop that is winding down cannot emit stale events.
    private var generation = 0
    private var lastActivity = Date()

    /// Exposed for tests that must prove the child is gone.
    internal var currentPID: Int32?

    public init(host: HostConfig, options: SSHSessionOptions = .init()) {
        self.host = host
        self.options = options
    }

    /// Starts (or restarts) the connection loop. The stream finishes only after stop().
    /// State sequence: .connecting, then .up on first frame; on exit/failure .unreachable + .error, wait backoff, .connecting again.
    public func events() -> AsyncStream<SessionEvent> {
        let (stream, cont) = AsyncStream.makeStream(of: SessionEvent.self, bufferingPolicy: .unbounded)
        haltLoop()
        continuation?.finish()
        continuation = cont
        startLoop()
        return stream
    }

    /// Terminates the process (SIGTERM, then SIGKILL after 2 s), state .paused, finishes the stream.
    public func stop() {
        haltLoop()
        continuation?.yield(.state(.paused))
        continuation?.finish()
        continuation = nil
    }

    /// E.g. Mac sleep: kill the process, emit .paused, do not reconnect until resume().
    public func pause() {
        haltLoop()
        continuation?.yield(.state(.paused))
    }

    /// Reconnects immediately, skipping any pending backoff.
    public func resume() {
        guard continuation != nil else { return }
        haltLoop()
        startLoop()
    }

    // MARK: - Loop

    private func startLoop() {
        generation += 1
        let gen = generation
        loopTask = Task { await self.runLoop(generation: gen) }
    }

    private func haltLoop() {
        generation += 1
        loopTask?.cancel()
        loopTask = nil
        runner?.terminate()
        runner = nil
        currentPID = nil
    }

    private func isCurrent(_ gen: Int) -> Bool { gen == generation && !Task.isCancelled }

    private func emit(_ event: SessionEvent, generation gen: Int) {
        guard isCurrent(gen) else { return }
        continuation?.yield(event)
    }

    private var stallTimeout: TimeInterval {
        options.stallTimeout ?? TimeInterval(3 * max(1, host.interval) + 20)
    }

    private func runLoop(generation gen: Int) async {
        var backoff = max(0, options.initialBackoff)
        while isCurrent(gen) {
            emit(.state(.connecting), generation: gen)
            let (gotFrame, message) = await runOnce(generation: gen)
            guard isCurrent(gen) else { return }
            emit(.state(.unreachable), generation: gen)
            emit(.error(message), generation: gen)
            if gotFrame { backoff = max(0, options.initialBackoff) }
            try? await Task.sleep(for: .seconds(backoff))
            backoff = min(max(backoff * 2, options.initialBackoff), options.maxBackoff)
        }
    }

    /// Runs one ssh process to completion. Returns whether any frame arrived and why it ended.
    private func runOnce(generation gen: Int) async -> (Bool, String) {
        var args = ["-T", "-o", "BatchMode=yes", "-o", "ConnectTimeout=10",
                    "-o", "ServerAliveInterval=15", "-o", "ServerAliveCountMax=3"]
        args += options.extraArguments
        args += [host.sshTarget, "sh", "-s", "--"] + Collector.arguments(for: host)

        let proc = ProcessRunner(executable: options.sshPath, arguments: args,
                                 environment: options.environment, stdin: Data(Collector.script.utf8))
        let pid: Int32
        do {
            pid = try proc.start()
        } catch {
            return (false, "Could not start \(options.sshPath): \(error.localizedDescription)")
        }
        guard isCurrent(gen) else { proc.terminate(); return (false, "") }
        runner = proc
        currentPID = pid
        lastActivity = Date()

        let timeout = stallTimeout
        let watchdog = Task { [weak self] in
            let tick = max(0.05, min(1, timeout / 4))
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(tick))
                guard let self, !Task.isCancelled else { return }
                if await self.isStalled(timeout: timeout) {
                    proc.terminate()
                    return
                }
            }
        }
        defer { watchdog.cancel() }

        var splitter = FrameSplitter()
        var gotFrame = false
        for await chunk in proc.output {
            guard isCurrent(gen) else { break }
            for frame in splitter.feed(String(decoding: chunk, as: UTF8.self)) {
                guard let snap = FrameParser.parse(frame) else { continue }
                lastActivity = Date()
                if !gotFrame {
                    gotFrame = true
                    emit(.state(.up), generation: gen)
                }
                emit(.snapshot(snap), generation: gen)
            }
        }

        let stalled = isStalled(timeout: timeout)
        let status = await proc.waitForExit()
        if runner === proc { runner = nil; currentPID = nil }

        if stalled {
            return (gotFrame, "No data from \(host.name) for \(Int(timeout.rounded())) s")
        }
        let stderr = proc.stderrText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !stderr.isEmpty { return (gotFrame, stderr) }
        return (gotFrame, "ssh exited with status \(status)")
    }

    private func isStalled(timeout: TimeInterval) -> Bool {
        Date().timeIntervalSince(lastActivity) > timeout
    }

    deinit {
        runner?.terminate()
        loopTask?.cancel()
        continuation?.finish()
    }
}
