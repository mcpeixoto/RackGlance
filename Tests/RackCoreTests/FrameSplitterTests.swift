import Testing
@testable import RackCore

private func beginCount(_ text: String) -> Int {
    text.split(separator: "\n").filter { $0.hasPrefix("@@begin") }.count
}

@Test(arguments: FixtureLoader.hosts)
func splitterFindsEveryFrameInFixture(host: String) throws {
    let text = try FixtureLoader.stream(host)
    let frames = try FixtureLoader.frames(host)
    #expect(frames.count == beginCount(text))
    #expect(frames.count >= 2)
    for frame in frames {
        #expect(frame.hasPrefix("@@begin "))
        #expect(frame.hasSuffix("@@end"))
        #expect(beginCount(frame) == 1)
    }
}

@Test func splitterIsIndependentOfChunkBoundaries() throws {
    let text = try FixtureLoader.stream("gamingmachine")
    let expected = try FixtureLoader.frames("gamingmachine")
    let bytes = Array(text.utf8)
    // Fixtures are ASCII, so any byte offset is a valid String boundary.
    for offset in 0...bytes.count {
        var s = FrameSplitter()
        var got = s.feed(String(decoding: bytes[..<offset], as: UTF8.self))
        got += s.feed(String(decoding: bytes[offset...], as: UTF8.self))
        #expect(got == expected, "split at byte \(offset)")
        if got != expected { break }
    }
}

@Test(arguments: [1, 7, 64, 4096])
func splitterHandlesSmallChunks(size: Int) throws {
    let text = try FixtureLoader.stream("vrserver")
    let expected = try FixtureLoader.frames("vrserver")
    let bytes = Array(text.utf8)
    var s = FrameSplitter()
    var got: [String] = []
    var i = 0
    while i < bytes.count {
        let end = min(bytes.count, i + size)
        got += s.feed(String(decoding: bytes[i..<end], as: UTF8.self))
        i = end
    }
    #expect(got == expected)
}

@Test func splitterDropsGarbageBeforeFirstFrame() {
    var s = FrameSplitter()
    let frames = s.feed("Welcome to Ubuntu\nmotd @@end noise\n@@end\n@@begin 100\n@@load\n1 2 3\n@@end\ntrailing")
    #expect(frames == ["@@begin 100\n@@load\n1 2 3\n@@end"])
}

@Test func splitterHandlesCRLF() {
    var s = FrameSplitter()
    #expect(s.feed("@@begin 5\r\n@@load\r\n1 2 3\r\n@@end\r\n") == ["@@begin 5\n@@load\n1 2 3\n@@end"])
}

@Test func splitterRestartsOnBeginWithoutEnd() {
    var s = FrameSplitter()
    let frames = s.feed("@@begin 1\n@@load\n1 2 3\n@@begin 2\n@@load\n4 5 6\n@@end\n")
    #expect(frames == ["@@begin 2\n@@load\n4 5 6\n@@end"])
}

@Test func splitterResyncsAfterOversizedFrame() {
    var s = FrameSplitter()
    #expect(s.feed("@@begin 1\n").isEmpty)
    let line = String(repeating: "x", count: 1023) + "\n"
    let block = String(repeating: line, count: 1024) // 1 MiB of complete lines
    for _ in 0..<5 { #expect(s.feed(block).isEmpty) }
    // The overflowed frame's @@end must not resurrect it.
    #expect(s.feed("@@end\n").isEmpty)
    #expect(s.feed("@@begin 2\n@@end\n") == ["@@begin 2\n@@end"])
}

@Test func splitterResyncsAfterOversizedLine() {
    var s = FrameSplitter()
    #expect(s.feed("@@begin 1\n").isEmpty)
    let chunk = String(repeating: "y", count: 1024 * 1024)
    for _ in 0..<5 { #expect(s.feed(chunk).isEmpty) }
    // The tail of the runaway line looks like a marker but is still part of that line.
    #expect(s.feed("@@end\n").isEmpty)
    #expect(s.feed("@@begin 3\n@@end\n") == ["@@begin 3\n@@end"])
}
