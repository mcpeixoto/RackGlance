import Testing
@testable import RackCore

@Test func retriesKeepUnreachable() {
    #expect(visibleState(current: .unreachable, reported: .connecting) == .unreachable)
    #expect(visibleState(current: .unreachable, reported: .up) == .up)
    #expect(visibleState(current: .connecting, reported: .connecting) == .connecting)
    #expect(visibleState(current: .paused, reported: .connecting) == .connecting)
    #expect(visibleState(current: .up, reported: .unreachable) == .unreachable)
}
