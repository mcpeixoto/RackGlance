import Foundation
import Testing
@testable import RackCore

/// Runs the collector's real @@ci code against a fake runner tree and a fake `ps`, so the awk
/// extraction is tested with this Mac's awk (a third dialect next to gawk and mawk on the hosts).
struct CICollectorTests {
    private struct Tree {
        let root: URL
        var runners: URL { root.appendingPathComponent("actions-runners/repos") }
    }

    private static func makeTree(psLines: (String) -> [String]) throws -> Tree {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("rackglance-ci-\(UUID().uuidString)")
        let tree = Tree(root: root)
        let fm = FileManager.default
        let bin = root.appendingPathComponent("bin")
        try fm.createDirectory(at: bin, withIntermediateDirectories: true)
        let ps = bin.appendingPathComponent("ps")
        let body = psLines(tree.runners.path).map { "printf '%s\\n' '\($0)'" }.joined(separator: "\n")
        try "#!/bin/sh\n\(body)\n".write(to: ps, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: ps.path)
        return tree
    }

    private static func addRunner(_ tree: Tree, dir: String, runnerFile: String?) throws -> URL {
        let base = tree.runners.appendingPathComponent(dir)
        try FileManager.default.createDirectory(at: base.appendingPathComponent("_diag"), withIntermediateDirectories: true)
        if let runnerFile { try Data(runnerFile.utf8).write(to: base.appendingPathComponent(".runner")) }
        return base
    }

    /// A Worker log shaped like the real ones: thousands of lines, the github context as
    /// pretty-printed k/v pairs, a later decoy pair that must not win, and the result at the end.
    private static func writeLog(_ base: URL, name: String, repo: String, runID: String, workflow: String, job: String,
                                 result: String?, end: String, mtime: Date) throws {
        var lines = ["[2026-11-28 15:00:00Z INFO HostContext] Well known directory 'Bin': '/fake'"]
        lines += (0..<300).map { "[2026-11-28 15:00:00Z INFO Worker] filler \($0)" }
        lines += ["{", "  \"jobDisplayName\": \"\(job)\",", "  \"contextData\": {", "    \"github\": {", "      \"d\": ["]
        for (k, v) in [("repository", repo), ("run_id", runID), ("run_number", "42"), ("workflow", workflow),
                       ("event_name", "pull_request"), ("ref_name", "7/merge")] {
            lines += ["        {", "          \"k\": \"\(k)\",", "          \"v\": \"\(v)\"", "        },"]
        }
        lines += ["          \"k\": \"workflow\",", "          \"v\": \"Decoy\"", "  \"jobDisplayName\": \"decoy\","]
        lines += (0..<3000).map { "[2026-11-28 15:00:01Z INFO StepsRunner] step line \($0)" }
        if let result {
            lines.append("[\(end) INFO JobRunner] Job result after all job steps finish: \(result)")
            lines.append("[\(end) INFO Worker] Job completed.")
        }
        let url = base.appendingPathComponent("_diag/\(name)")
        try (lines.joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: mtime], ofItemAtPath: url.path)
    }

    private static func runCI(_ tree: Tree) throws -> String {
        let script = Collector.script
        let head = try #require(script.range(of: "\nwhile :; do")).lowerBound
        let program = String(script[..<head]) + "\nci_jobs\n"
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-s"]
        process.environment = ["PATH": tree.root.appendingPathComponent("bin").path + ":/usr/bin:/bin", "LC_ALL": "C"]
        let input = Pipe(), output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        try process.run()
        input.fileHandleForWriting.write(Data(program.utf8))
        try input.fileHandleForWriting.close()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }

    @Test func extractsRunnersRunningAndFinishedJobs() throws {
        let tree = try Self.makeTree { r in [
            " 3600 \(r)/widgets--1/bin/Runner.Listener run",
            "  125 \(r)/widgets--1/bin.2.338.2/Runner.Worker spawnclient 110 113",
            " 7200 \(r)/gadgets--1/bin/Runner.Listener run",
            "  100 \(r)/plain/bin/Runner.Listener run",
            " 9999 /usr/bin/awk /Runner.Listener/",
        ] }
        defer { try? FileManager.default.removeItem(at: tree.root) }
        let widgets = try Self.addRunner(tree, dir: "widgets--1", runnerFile: "\u{FEFF}{\n  \"agentId\": 2,\n  \"agentName\": \"buildbox-1\",\n  \"gitHubUrl\": \"https://github.com/acme/widgets\",\n  \"workFolder\": \"_work\"\n}")
        let gadgets = try Self.addRunner(tree, dir: "gadgets--1", runnerFile: "{\"agentName\": \"buildbox-2\", \"gitHubUrl\": \"https://github.com/acme\"}")
        _ = try Self.addRunner(tree, dir: "plain", runnerFile: nil)
        let now = Date()
        try Self.writeLog(widgets, name: "Worker_20261128-150000-utc.log", repo: "acme/widgets", runID: "111", workflow: "CI",
                          job: "test", result: "Succeeded", end: "2026-11-28 15:04:30Z", mtime: now.addingTimeInterval(-600))
        try Self.writeLog(widgets, name: "Worker_20261128-151000-utc.log", repo: "acme/widgets", runID: "222", workflow: "CI",
                          job: "build\tlinux", result: nil, end: "", mtime: now)
        try Self.writeLog(gadgets, name: "Worker_20261128-140000-utc.log", repo: "acme/gadgets", runID: "333", workflow: "Release",
                          job: "publish", result: "Canceled", end: "2026-11-28 14:01:00Z", mtime: now.addingTimeInterval(-3600))

        let out = try Self.runCI(tree)
        #expect(out.hasPrefix("@@ci\n"))
        let snap = try #require(FrameParser.parse("@@begin 1\n" + out + "@@end"))
        let ci = try #require(snap.ci)

        #expect(ci.runners == [
            CIRunner(name: "buildbox-1", gitHubURL: "https://github.com/acme/widgets", busy: true, directory: "widgets--1"),
            CIRunner(name: "buildbox-2", gitHubURL: "https://github.com/acme", busy: false, directory: "gadgets--1"),
            CIRunner(name: "plain", gitHubURL: "", busy: false, directory: "plain"),
        ])
        #expect(ci.runners.map(\.repo) == ["acme/widgets", nil, nil])

        // The running worker's log is the newest one of its runner directory.
        #expect(ci.running == [CIJob(runner: "buildbox-1", elapsed: 125, repo: "acme/widgets", runID: "222", runNumber: "42",
                                     workflow: "CI", job: "build linux", event: "pull_request", ref: "7/merge")])

        // Newest first; the running job's log is not listed as finished.
        #expect(ci.finished.map(\.runID) == ["111", "333"])
        let done = ci.finished[0]
        #expect(done.runner == "buildbox-1")
        #expect(done.result == .succeeded)
        #expect(done.workflow == "CI")
        #expect(done.job == "test")
        #expect(done.started == GitHubDate.parse("2026-11-28T15:00:00Z"))
        #expect(done.finished == GitHubDate.parse("2026-11-28T15:04:30Z"))
        #expect(done.duration == 270)
        #expect(done.url?.absoluteString == "https://github.com/acme/widgets/actions/runs/111")
        #expect(ci.finished[1].result == .cancelled)
        #expect(ci.finished[1].runner == "buildbox-2")
    }

    @Test func emitsNothingWithoutRunners() throws {
        let tree = try Self.makeTree { _ in [" 10 /usr/sbin/sshd -D", " 5 /usr/bin/awk /Runner.Worker/"] }
        defer { try? FileManager.default.removeItem(at: tree.root) }
        #expect(try Self.runCI(tree) == "")
    }

    @Test func idleRunnerWithoutLogsStillListed() throws {
        let tree = try Self.makeTree { r in [" 50 \(r)/solo/bin/Runner.Listener run"] }
        defer { try? FileManager.default.removeItem(at: tree.root) }
        _ = try Self.addRunner(tree, dir: "solo", runnerFile: "{\n  \"agentName\": \"solo\",\n  \"gitHubUrl\": \"https://github.com/acme/solo\"\n}")
        let out = try Self.runCI(tree)
        #expect(out == "@@ci\nrunner\tsolo\thttps://github.com/acme/solo\t0\tsolo\n")
    }
}
