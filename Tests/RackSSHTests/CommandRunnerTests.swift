import Foundation
import Testing
@testable import RackSSH

@Test func commandRunnerCapturesOutputAndStatus() async {
    let ok = await CommandRunner.run("/bin/sh", ["-c", "printf hello; printf oops >&2; exit 3"])
    #expect(String(decoding: ok.stdout, as: UTF8.self) == "hello")
    #expect(ok.stderr == "oops")
    #expect(ok.status == 3)
    #expect(!ok.timedOut)
}

@Test func commandRunnerTimesOut() async {
    let r = await CommandRunner.run("/bin/sh", ["-c", "exec sleep 30"], timeout: .milliseconds(300))
    #expect(r.timedOut)
    #expect(r.status != 0)
}

@Test func commandRunnerReportsMissingExecutable() async {
    let r = await CommandRunner.run("/nonexistent/gh", ["api"])
    #expect(r.status == -1)
}
