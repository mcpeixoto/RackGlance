import Foundation

public struct CommandResult: Sendable, Equatable {
    public var status: Int32
    public var stdout: Data
    /// Last few KiB only, as with ssh.
    public var stderr: String
    public var timedOut: Bool
}

/// Runs a short-lived command to completion (the `gh` CLI for the GitHub queue). No shell is
/// involved: arguments go to the executable as they are.
public enum CommandRunner {
    /// stdout beyond this is dropped; an API page is far smaller.
    static let maxOutputBytes = 8 * 1024 * 1024

    public static func run(_ executable: String, _ arguments: [String], environment: [String: String]? = nil,
                           timeout: Duration = .seconds(30)) async -> CommandResult {
        let runner = ProcessRunner(executable: executable, arguments: arguments, environment: environment, stdin: Data())
        do {
            _ = try runner.start()
        } catch {
            return CommandResult(status: -1, stdout: Data(), stderr: error.localizedDescription, timedOut: false)
        }
        let watchdog = Task {
            try await Task.sleep(for: timeout)
            runner.terminate()
            return true
        }
        var out = Data()
        for await chunk in runner.output where out.count < maxOutputBytes {
            out.append(chunk.prefix(maxOutputBytes - out.count))
        }
        let status = await runner.waitForExit()
        watchdog.cancel()
        let timedOut = (try? await watchdog.value) ?? false
        return CommandResult(status: status, stdout: out, stderr: runner.stderrText, timedOut: timedOut)
    }
}
