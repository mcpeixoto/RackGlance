import Foundation
import RackCore

/// Reads captured collector output straight from the source tree, so fixtures need no bundle resources.
enum FixtureLoader {
    static let hosts = ["vrserver", "vps", "gamingmachine"]

    static var fixturesDirectory: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()   // RackCoreTests
            .deletingLastPathComponent()   // Tests
            .appendingPathComponent("Fixtures")
    }

    static func stream(_ name: String) throws -> String {
        try String(contentsOf: fixturesDirectory.appendingPathComponent(name).appendingPathComponent("stream.txt"), encoding: .utf8)
    }

    static func frames(_ name: String) throws -> [String] {
        var splitter = FrameSplitter()
        return splitter.feed(try stream(name))
    }

    static func snapshots(_ name: String) throws -> [Snapshot] {
        try frames(name).compactMap(FrameParser.parse)
    }
}
