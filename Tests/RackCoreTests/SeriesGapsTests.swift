import Foundation
import Testing
@testable import RackCore

private let t0 = Date(timeIntervalSince1970: 1_700_000_000)
private func pt(_ offset: TimeInterval, _ v: Double = 0) -> (Date, Double) { (t0.addingTimeInterval(offset), v) }

@Test func splitEmptyYieldsNoRuns() {
    #expect(SeriesGaps.split([], maxGap: 15).isEmpty)
}

@Test func splitKeepsContinuousSeriesWhole() {
    let points = (0..<10).map { pt(Double($0) * 5, Double($0)) }
    let runs = SeriesGaps.split(points, maxGap: 15)
    #expect(runs.count == 1)
    #expect(runs[0].map(\.1) == (0..<10).map(Double.init))
}

@Test func splitBreaksOnlyWhereGapExceedsLimit() {
    // 5 s steps, a 15 s step (exactly the limit, kept), then a 16 s hole and a 10 min outage.
    let points = [pt(0, 1), pt(5, 2), pt(20, 3), pt(36, 4), pt(41, 5), pt(641, 6)]
    let runs = SeriesGaps.split(points, maxGap: 15)
    #expect(runs.map { $0.map(\.1) } == [[1, 2, 3], [4, 5], [6]])
}

@Test func splitWithoutPositiveLimitNeverSplits() {
    let points = [pt(0), pt(1000), pt(100_000)]
    #expect(SeriesGaps.split(points, maxGap: 0).count == 1)
    #expect(SeriesGaps.split(points, maxGap: .infinity).count == 1)
    #expect(SeriesGaps.split(points, maxGap: .nan).count == 1)
}

@Test func nearestIndexPicksClosestPoint() {
    let points = [pt(0), pt(10), pt(20), pt(30)]
    #expect(SeriesGaps.nearestIndex(points, to: t0.addingTimeInterval(-50), time: { $0.0 }) == 0)
    #expect(SeriesGaps.nearestIndex(points, to: t0.addingTimeInterval(4), time: { $0.0 }) == 0)
    #expect(SeriesGaps.nearestIndex(points, to: t0.addingTimeInterval(6), time: { $0.0 }) == 1)
    #expect(SeriesGaps.nearestIndex(points, to: t0.addingTimeInterval(20), time: { $0.0 }) == 2)
    #expect(SeriesGaps.nearestIndex(points, to: t0.addingTimeInterval(99), time: { $0.0 }) == 3)
    // Exactly halfway prefers the earlier point.
    #expect(SeriesGaps.nearestIndex(points, to: t0.addingTimeInterval(15), time: { $0.0 }) == 1)
}

@Test func nearestIndexRespectsTolerance() {
    let points = [pt(0), pt(600)]
    #expect(SeriesGaps.nearestIndex(points, to: t0.addingTimeInterval(300), tolerance: 15, time: { $0.0 }) == nil)
    #expect(SeriesGaps.nearestIndex(points, to: t0.addingTimeInterval(590), tolerance: 15, time: { $0.0 }) == 1)
    #expect(SeriesGaps.nearestIndex([(Date, Double)](), to: t0, time: { $0.0 }) == nil)
}

@Test func axisLoadUsesAtMostOneDecimal() {
    #expect(Formatting.axisLoad(75) == "75")
    #expect(Formatting.axisLoad(50.0) == "50")
    #expect(Formatting.axisLoad(2.5) == "2.5")
    #expect(Formatting.axisLoad(0.25) == "0.3")
    #expect(Formatting.axisLoad(1.96) == "2")
    #expect(Formatting.axisLoad(0) == "0")
    #expect(Formatting.axisLoad(.nan) == "-")
}
