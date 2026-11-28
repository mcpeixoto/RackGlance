import Foundation
import Testing
@testable import RackCore

@Test func sshErrorsMapToFriendlyText() {
    #expect(SSHErrorText.friendly("ssh: Could not resolve hostname steamdeck.local: nodename nor servname provided, or not known") == "Host name not found")
    #expect(SSHErrorText.friendly("ssh: connect to host 10.0.0.5 port 22: Connection timed out") == "Connection timed out")
    #expect(SSHErrorText.friendly("ssh: connect to host 10.0.0.5 port 22: Operation timed out") == "Connection timed out")
    #expect(SSHErrorText.friendly("ssh: connect to host 10.0.0.5 port 22: Connection refused") == "Connection refused")
    #expect(SSHErrorText.friendly("user@host: Permission denied (publickey,password).") == "SSH authentication failed")
    #expect(SSHErrorText.friendly("Host key verification failed.") == "Host key changed or unknown")
    #expect(SSHErrorText.friendly("ssh: connect to host 10.0.0.5 port 22: Network is unreachable") == "Network unreachable")
    #expect(SSHErrorText.friendly("ssh: connect to host 10.0.0.5 port 22: No route to host") == "Network unreachable")
}

@Test func sshErrorMatchingIgnoresCase() {
    #expect(SSHErrorText.friendly("CONNECTION REFUSED") == "Connection refused")
}

@Test func changedHostKeyWarningIsNotReportedAsAuthFailure() {
    let stderr = """
    @@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@
    @    WARNING: REMOTE HOST IDENTIFICATION HAS CHANGED!     @
    @@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@
    Host key verification failed.
    """
    #expect(SSHErrorText.friendly(stderr) == "Host key changed or unknown")
}

@Test func unknownSSHErrorFallsBackToLastLineTrimmed() {
    #expect(SSHErrorText.friendly("Warning: something\n  collector exited with status 127  \n\n") == "collector exited with status 127")
    #expect(SSHErrorText.friendly("") == "Connection failed")
    #expect(SSHErrorText.friendly("   \n ") == "Connection failed")
}

@Test func usageLevelUsesBarThresholds() {
    #expect(UsageLevel(percent: 1) == .normal)
    #expect(UsageLevel(percent: 74.9) == .normal)
    #expect(UsageLevel(percent: 75) == .elevated)
    #expect(UsageLevel(percent: 89.9) == .elevated)
    #expect(UsageLevel(percent: 90) == .critical)
    #expect(UsageLevel(percent: 100) == .critical)
    #expect(UsageLevel(percent: .nan) == .normal)
}

@Test func usageLevelForLoadIsPerCore() {
    #expect(UsageLevel(load: 11.9, cores: 12) == .normal)
    #expect(UsageLevel(load: 12, cores: 12) == .elevated)
    #expect(UsageLevel(load: 24, cores: 12) == .critical)
    #expect(UsageLevel(load: 63.5, cores: 12) == .critical)
    #expect(UsageLevel(load: 5, cores: 0) == .normal)
    #expect(UsageLevel(load: .infinity, cores: 4) == .normal)
}

@Test func loadFormatsForTheCard() {
    #expect(Formatting.loadShort(63.514) == "63.5")
    #expect(Formatting.loadShort(0) == "0.0")
    #expect(Formatting.loadShort(.nan) == "-")
    #expect(Formatting.loadPerCore(63.51, cores: 12) == "5.3× cores")
    #expect(Formatting.loadPerCore(0.4, cores: 4) == "0.1× cores")
    #expect(Formatting.loadPerCore(1, cores: 0) == nil)
    #expect(Formatting.loadPerCore(.nan, cores: 4) == nil)
}

@Test func hostsUpSummary() {
    #expect(Formatting.hostsUp(3, of: 4) == "3 of 4 hosts up")
    #expect(Formatting.hostsUp(4, of: 4) == "All 4 hosts up")
    #expect(Formatting.hostsUp(1, of: 1) == "1 host up")
    #expect(Formatting.hostsUp(0, of: 2) == "0 of 2 hosts up")
    #expect(Formatting.hostsUp(0, of: 0) == "No hosts enabled")
}

@Test func countPluralises() {
    #expect(Formatting.count(1, "alert") == "1 alert")
    #expect(Formatting.count(6, "alert") == "6 alerts")
    #expect(Formatting.count(2, "failed unit") == "2 failed units")
    #expect(Formatting.count(0, "container") == "0 containers")
}
