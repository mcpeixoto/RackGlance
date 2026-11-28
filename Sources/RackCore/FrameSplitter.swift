import Foundation

/// Reassembles collector frames from an ssh stdout stream that arrives in arbitrary chunks.
public struct FrameSplitter: Sendable {
    /// A host that never prints `@@end` (broken script, binary garbage) must not grow memory forever.
    static let maxBufferedBytes = 4 * 1024 * 1024

    private static let newline = UInt8(ascii: "\n")

    /// Bytes of the line still waiting for its newline.
    private var partial: [UInt8] = []
    /// Complete lines of the frame being assembled; empty while outside a frame.
    private var frameLines: [String] = []
    private var frameBytes = 0
    private var inFrame = false
    /// After an overflow inside a line we are mid-line, so the rest of that line is junk
    /// and must not be mistaken for the start of a marker.
    private var skippingToNewline = false

    public init() {}

    /// Feed arbitrary stdout chunks (may split lines/frames anywhere). Returns complete frames,
    /// each the text from "@@begin" through "@@end" inclusive. Text before the first @@begin is dropped.
    /// Buffer is capped at 4 MiB; if exceeded without @@end, drop buffered data and resync on next @@begin.
    public mutating func feed(_ chunk: String) -> [String] {
        var frames: [String] = []
        var start = 0
        let bytes = Array(chunk.utf8)
        for (i, byte) in bytes.enumerated() where byte == Self.newline {
            partial.append(contentsOf: bytes[start..<i])
            start = i + 1
            if skippingToNewline {
                skippingToNewline = false
                partial.removeAll(keepingCapacity: true)
                continue
            }
            let line = String(decoding: partial, as: UTF8.self)
            partial.removeAll(keepingCapacity: true)
            if let frame = consume(line: line) { frames.append(frame) }
        }
        if start < bytes.count {
            if skippingToNewline {
                // Still inside the overflowed line: nothing here is worth keeping.
            } else {
                partial.append(contentsOf: bytes[start...])
                if frameBytes + partial.count > Self.maxBufferedBytes {
                    resetFrame()
                    partial.removeAll()
                    skippingToNewline = true
                }
            }
        }
        return frames
    }

    private mutating func consume(line rawLine: String) -> String? {
        let line = rawLine.hasSuffix("\r") ? String(rawLine.dropLast()) : rawLine
        if line.hasPrefix("@@begin") {
            // A new begin without an end means the previous frame was truncated; start over.
            resetFrame()
            inFrame = true
            append(line)
            return nil
        }
        guard inFrame else { return nil }
        append(line)
        if line == "@@end" {
            let frame = frameLines.joined(separator: "\n")
            resetFrame()
            return frame
        }
        if frameBytes > Self.maxBufferedBytes { resetFrame() }
        return nil
    }

    private mutating func append(_ line: String) {
        frameLines.append(line)
        frameBytes += line.utf8.count + 1
    }

    private mutating func resetFrame() {
        frameLines.removeAll()
        frameBytes = 0
        inFrame = false
    }
}
