import Foundation
import Testing
@testable import RackStore

@Test func stepMatchesStoredSpacing() {
    #expect(Resolution.raw.step(rawInterval: 5) == 5)
    #expect(Resolution.minute.step(rawInterval: 5) == 60)
    #expect(Resolution.quarterHour.step(rawInterval: 5) == 900)
    // A zero or negative interval must not make every point its own segment.
    #expect(Resolution.raw.step(rawInterval: 0) == 1)
}

@Test func maxGapIsThreeSteps() {
    #expect(Resolution.raw.maxGap(rawInterval: 5) == 15)
    #expect(Resolution.minute.maxGap(rawInterval: 5) == 180)
    #expect(Resolution.quarterHour.maxGap(rawInterval: 10) == 2700)
}

@Test func rangesMapToExpectedResolution() {
    #expect(MetricStore.resolution(for: 3600) == .raw)
    #expect(MetricStore.resolution(for: 86_400) == .minute)
    #expect(MetricStore.resolution(for: 7 * 86_400) == .quarterHour)
}
