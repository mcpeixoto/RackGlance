import Foundation

/// One spawned child process with piped stdio. Foundation's `Process` is not Sendable and its
/// callbacks arrive on arbitrary threads, so all mutable state sits behind a lock and the
/// async surface (`output`, `waitForExit`) never blocks a cooperative thread.
final class ProcessRunner: @unchecked Sendable {
    /// ssh stderr can be chatty (banners, warnings); only the tail explains why it died.
    static let stderrTailLimit = 4 * 1024
    /// A grandchild that inherited our pipes can keep them open after the child exits;
    /// do not wait on EOF forever.
    static let eofGraceAfterExit: TimeInterval = 0.5
    static let killDelay: TimeInterval = 2

    let output: AsyncStream<Data>
    private let outputContinuation: AsyncStream<Data>.Continuation

    private let process = Process()
    private let stdinPipe = Pipe()
    private let stdoutPipe = Pipe()
    private let stderrPipe = Pipe()
    private let stdinData: Data

    private let lock = NSLock()
    private var stderrTail = Data()
    private var stdoutEOF = false
    private var stderrEOF = false
    private var exitStatus: Int32?
    private var finished = false
    private var exitWaiters: [CheckedContinuation<Int32, Never>] = []

    init(executable: String, arguments: [String], environment: [String: String]?, stdin: Data) {
        (output, outputContinuation) = AsyncStream.makeStream(of: Data.self, bufferingPolicy: .unbounded)
        stdinData = stdin
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        if let environment {
            process.environment = ProcessInfo.processInfo.environment.merging(environment) { _, new in new }
        }
        process.standardInput = stdinPipe
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe
    }

    /// Launches the child and returns its pid. On failure nothing is left open.
    func start() throws -> Int32 {
        process.terminationHandler = { [weak self] proc in
            self?.didExit(status: proc.terminationStatus)
        }
        stdoutPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            self?.didRead(stdout: data)
        }
        stderrPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            self?.didRead(stderr: data)
        }
        do {
            try process.run()
        } catch {
            stdoutPipe.fileHandleForReading.readabilityHandler = nil
            stderrPipe.fileHandleForReading.readabilityHandler = nil
            closeQuietly(stdinPipe.fileHandleForWriting)
            closeQuietly(stdinPipe.fileHandleForReading)
            closeQuietly(stdoutPipe.fileHandleForReading)
            closeQuietly(stdoutPipe.fileHandleForWriting)
            closeQuietly(stderrPipe.fileHandleForReading)
            closeQuietly(stderrPipe.fileHandleForWriting)
            lock.withLock { finished = true; exitStatus = -1 }
            outputContinuation.finish()
            throw error
        }
        // Our copies of the child's ends must go, or we would never see EOF.
        closeQuietly(stdinPipe.fileHandleForReading)
        closeQuietly(stdoutPipe.fileHandleForWriting)
        closeQuietly(stderrPipe.fileHandleForWriting)

        let writer = stdinPipe.fileHandleForWriting
        // A child that exits before reading the script would otherwise SIGPIPE the whole app.
        _ = fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1)
        let data = stdinData
        DispatchQueue.global(qos: .utility).async {
            try? writer.write(contentsOf: data)
            try? writer.close()
        }
        return process.processIdentifier
    }

    var stderrText: String {
        lock.withLock { String(decoding: stderrTail, as: UTF8.self) }
    }

    /// Exit status once the child has exited and its output has drained (or the grace expired).
    func waitForExit() async -> Int32 {
        await withCheckedContinuation { cont in
            let ready: Int32? = lock.withLock {
                if finished, let exitStatus { return exitStatus }
                exitWaiters.append(cont)
                return nil
            }
            if let ready { cont.resume(returning: ready) }
        }
    }

    /// SIGTERM now, SIGKILL after `killDelay` if the child ignored it. Safe to call repeatedly.
    func terminate() {
        let pid: Int32? = lock.withLock {
            exitStatus == nil && process.isRunning ? process.processIdentifier : nil
        }
        guard let pid, pid > 0 else { return }
        kill(pid, SIGTERM)
        DispatchQueue.global().asyncAfter(deadline: .now() + Self.killDelay) { [self] in
            // Checking our own exit flag guards against signalling a recycled pid.
            let stillRunning = lock.withLock { exitStatus == nil }
            if stillRunning { kill(pid, SIGKILL) }
        }
    }

    // MARK: - Callbacks (arbitrary threads)

    private func didRead(stdout data: Data) {
        if data.isEmpty {
            stdoutPipe.fileHandleForReading.readabilityHandler = nil
            lock.withLock { stdoutEOF = true }
            outputContinuation.finish()
            finishIfDrained()
        } else {
            outputContinuation.yield(data)
        }
    }

    private func didRead(stderr data: Data) {
        if data.isEmpty {
            stderrPipe.fileHandleForReading.readabilityHandler = nil
            lock.withLock { stderrEOF = true }
            finishIfDrained()
            return
        }
        lock.withLock {
            stderrTail.append(data)
            if stderrTail.count > Self.stderrTailLimit {
                stderrTail = Data(stderrTail.suffix(Self.stderrTailLimit))
            }
        }
    }

    private func didExit(status: Int32) {
        lock.withLock { exitStatus = status }
        finishIfDrained()
        DispatchQueue.global().asyncAfter(deadline: .now() + Self.eofGraceAfterExit) { [self] in
            finish(force: true)
        }
    }

    private func finishIfDrained() { finish(force: false) }

    private func finish(force: Bool) {
        let result: (Int32, [CheckedContinuation<Int32, Never>])? = lock.withLock {
            guard !finished, let exitStatus, force || (stdoutEOF && stderrEOF) else { return nil }
            finished = true
            let waiters = exitWaiters
            exitWaiters.removeAll()
            return (exitStatus, waiters)
        }
        guard let (status, waiters) = result else { return }
        stdoutPipe.fileHandleForReading.readabilityHandler = nil
        stderrPipe.fileHandleForReading.readabilityHandler = nil
        closeQuietly(stdoutPipe.fileHandleForReading)
        closeQuietly(stderrPipe.fileHandleForReading)
        outputContinuation.finish()
        for waiter in waiters { waiter.resume(returning: status) }
    }

    private func closeQuietly(_ handle: FileHandle) {
        try? handle.close()
    }

    deinit {
        // No delayed SIGKILL here: a closure scheduled from deinit cannot keep self alive.
        if exitStatus == nil, process.isRunning {
            kill(process.processIdentifier, SIGKILL)
        }
        outputContinuation.finish()
    }
}
