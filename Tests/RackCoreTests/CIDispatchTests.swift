import Foundation
import Testing
@testable import RackCore

struct CIDispatchTests {
    private static let json = #"""
    {"version":1,"now":10000,"hosts":[{"name":"buildbox","cap":5,"online":true,"accepting":false,"running":1},{"name":"steamdeck","cap":3,"online":false,"accepting":false,"running":0}],"queue":[{"id":1,"repo":"acme/widgets","run_id":11,"workflow":"CI","name":"test","branch":"a","labels":["self-hosted"],"conclusion":null,"runner":"","created_at":9000,"started_at":null,"completed_at":null,"host":null,"typical_s":null},{"id":2,"repo":"acme/gadgets","run_id":null,"workflow":"","name":"","branch":"","labels":["self-hosted"],"conclusion":null,"runner":"","created_at":9900,"started_at":null,"completed_at":null,"host":null,"typical_s":null},{"id":3,"repo":"acme/gadgets","run_id":13,"workflow":"CI","name":"lint","branch":"b","labels":[],"conclusion":null,"runner":"","created_at":9800,"started_at":null,"completed_at":null,"host":null,"typical_s":null},{"broken":true}],"running":[{"id":4,"repo":"acme/widgets","run_id":14,"workflow":"CI","name":"build","branch":"c","labels":[],"conclusion":null,"runner":"buildbox-14","created_at":9000,"started_at":9400,"completed_at":null,"host":"buildbox","typical_s":200}],"recent":[{"id":5,"repo":"acme/widgets","run_id":15,"workflow":"CI","name":"build","branch":"d","labels":[],"conclusion":"failure","runner":"steamdeck-15","created_at":1,"started_at":8000,"completed_at":8090,"host":"steamdeck","typical_s":null},{"id":6,"repo":"acme/app","run_id":16,"workflow":"iOS","name":"archive","branch":"e","labels":[],"conclusion":"success","runner":"mac-m4","created_at":1,"started_at":8000,"completed_at":8500,"host":"mac-m4","typical_s":null}]}
    """#

    private func report() throws -> CIDispatch {
        let snap = try #require(FrameParser.parse("@@begin 1\n@@dispatch\n\(Self.json)\n\n@@end"))
        return try #require(snap.dispatch)
    }

    @Test func groupsTheQueueByRepository() throws {
        let d = try report()
        #expect(d.queueByRepo.map(\.name) == ["gadgets", "widgets"])
        #expect(d.queueByRepo[0].jobs.map(\.id) == [3, 2])
        #expect(d.queueByRepo[0].oldestWait(now: d.now) == 200)
        #expect(d.queueByRepo[0].jobs[1].title == "Job 2")
        #expect(d.queueByRepo[0].jobs[1].url == nil)
    }

    @Test func listsEveryMachineIncludingUnmanagedRunners() throws {
        let d = try report()
        #expect(d.machines.map(\.name) == ["buildbox", "steamdeck", "mac-m4"])
        #expect(d.running(on: "buildbox").map(\.id) == [4])
        #expect(d.recent(on: "steamdeck").first?.result == .failed)
        #expect(d.recent(on: "steamdeck").first?.duration == 90)
        #expect(d.recent(on: "mac-m4").first?.result == .succeeded)
    }

    @Test func flagsJobsFarBeyondTheirUsualTime() throws {
        let job = try #require(try report().running.first)
        let start = Date(timeIntervalSince1970: 9400)
        #expect(!job.isSlow(now: start.addingTimeInterval(390)))
        #expect(job.isSlow(now: start.addingTimeInterval(400)))
        var short = job
        short.typical = 10
        #expect(!short.isSlow(now: start.addingTimeInterval(100)))
        short.typical = nil
        #expect(!short.isSlow(now: start.addingTimeInterval(9999)))
    }

    @Test func matchesMonitoredHostsToMachines() throws {
        let d = try report()
        #expect(d.machine(hostName: "Steam Deck", sshTarget: "deck@10.0.0.2")?.name == "steamdeck")
        #expect(d.machine(hostName: "Living room", sshTarget: "deck@steamdeck.local")?.name == "steamdeck")
        #expect(d.machine(hostName: "VPS", sshTarget: "root@203.0.113.10") == nil)
    }

    @Test func usesTheDispatcherClock() throws {
        let d = try report()
        let received = Date(timeIntervalSince1970: 50_000)
        #expect(d.serverNow(received.addingTimeInterval(7), receivedAt: received) == Date(timeIntervalSince1970: 10_007))
    }

    @Test func anUnansweredDispatcherIsNotAReport() throws {
        #expect(try #require(FrameParser.parse("@@begin 1\n@@dispatch\n\n@@end")).dispatch == nil)
        #expect(try #require(FrameParser.parse("@@begin 1\n@@dispatch\n{\"now\":\n@@end")).dispatch == nil)
    }

    /// Runs the collector's real function against a fake home and a fake curl.
    @Test func collectorAsksOnlyWhereTheDispatcherRuns() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("rackglance-dispatch-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let fm = FileManager.default
        let config = root.appendingPathComponent(".config/ci-dispatcher"), bin = root.appendingPathComponent("bin")
        try fm.createDirectory(at: config, withIntermediateDirectories: true)
        try fm.createDirectory(at: bin, withIntermediateDirectories: true)
        let curl = bin.appendingPathComponent("curl")
        try "#!/bin/sh\nprintf 'args:%s stdin:%s' \"$*\" \"$(cat)\"\n".write(to: curl, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: curl.path)
        try "s3cret\n".write(to: config.appendingPathComponent("token"), atomically: true, encoding: .utf8)

        func run() throws -> String {
            let script = Collector.script
            let head = try #require(script.range(of: "\nwhile :; do")).lowerBound
            let process = Process(), input = Pipe(), output = Pipe()
            process.executableURL = URL(fileURLWithPath: "/bin/sh")
            process.arguments = ["-s"]
            process.environment = ["HOME": root.path, "PATH": bin.path + ":/usr/bin:/bin"]
            process.standardInput = input
            process.standardOutput = output
            try process.run()
            input.fileHandleForWriting.write(Data((String(script[..<head]) + "\nci_dispatch\n").utf8))
            try input.fileHandleForWriting.close()
            let data = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return String(decoding: data, as: UTF8.self)
        }
        // A machine that only runs an agent has a token but no dispatcher.toml.
        #expect(try run() == "")
        try "org = \"acme\"\nlisten = \"127.0.0.1:9999\"  # here\n".write(to: config.appendingPathComponent("dispatcher.toml"), atomically: true, encoding: .utf8)
        #expect(try run() == "@@dispatch\nargs:-fsS -m 5 -H @- http://127.0.0.1:9999/ci stdin:Authorization: Bearer s3cret\n")
    }

    @Test func sshChildFindsHomebrewTools() {
        #expect(ToolPath.extended("/usr/bin:/bin") == "/usr/bin:/bin:/opt/homebrew/bin:/usr/local/bin")
        #expect(ToolPath.extended("/opt/homebrew/bin:/usr/bin") == "/opt/homebrew/bin:/usr/bin:/usr/local/bin")
    }
}
