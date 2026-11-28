import Foundation
import RackCore
import Testing
@testable import RackStore

// Divisible by both 60 and 900, so minute and quarter-hour buckets start exactly here.
private let base = Date(timeIntervalSince1970: 1_699_999_200)

private func sample(_ offset: TimeInterval, _ values: [MetricKey: Double]) -> MetricSample {
    MetricSample(timestamp: base.addingTimeInterval(offset), values: values)
}

/// 5 s cpu samples with value == index, covering minutes 0..2, plus one sample opening minute 3
/// so minutes 0..2 are complete.
private func seedThreeMinutes(_ store: MetricStore, host: UUID) throws {
    for i in 0..<36 { try store.insert(hostID: host, sample: sample(Double(i) * 5, [.cpuPercent: Double(i)])) }
    try store.insert(hostID: host, sample: sample(180, [.cpuPercent: 100]))
}

private let farPast = Date(timeIntervalSince1970: 0)
private let farFuture = Date(timeIntervalSince1970: 4_000_000_000)

@Test func insertAndQueryRaw() throws {
    let store = try MetricStore(path: ":memory:")
    let host = UUID()
    try store.insert(hostID: host, sample: sample(10, [.cpuPercent: 42, .memPercent: 7]))
    try store.insert(hostID: host, sample: sample(0, [.cpuPercent: 12]))
    try store.insert(hostID: host, sample: sample(20, [.cpuPercent: .nan]))

    let cpu = try store.series(hostID: host, key: .cpuPercent, from: base, to: base.addingTimeInterval(60), resolution: .raw)
    #expect(cpu == [
        SeriesPoint(timestamp: base, avg: 12, min: 12, max: 12),
        SeriesPoint(timestamp: base.addingTimeInterval(10), avg: 42, min: 42, max: 42),
    ])
    let mem = try store.series(hostID: host, key: .memPercent, from: base, to: base.addingTimeInterval(60), resolution: .raw)
    #expect(mem.map(\.avg) == [7])

    // Range is inclusive on both ends and excludes points outside it.
    let narrow = try store.series(hostID: host, key: .cpuPercent, from: base.addingTimeInterval(10), to: base.addingTimeInterval(10), resolution: .raw)
    #expect(narrow.count == 1)
}

@Test func minuteRollupAggregates() throws {
    let store = try MetricStore(path: ":memory:")
    let host = UUID()
    try seedThreeMinutes(store, host: host)
    try store.maintain(now: base.addingTimeInterval(200))

    let minutes = try store.series(hostID: host, key: .cpuPercent, from: farPast, to: farFuture, resolution: .minute)
    #expect(minutes.map(\.timestamp) == [base, base.addingTimeInterval(60), base.addingTimeInterval(120)])
    #expect(minutes[0] == SeriesPoint(timestamp: base, avg: 5.5, min: 0, max: 11))
    #expect(minutes[1] == SeriesPoint(timestamp: base.addingTimeInterval(60), avg: 17.5, min: 12, max: 23))
    #expect(minutes[2] == SeriesPoint(timestamp: base.addingTimeInterval(120), avg: 29.5, min: 24, max: 35))

    // The only quarter-hour bucket is also the newest, so it is not complete yet.
    let quarters = try store.series(hostID: host, key: .cpuPercent, from: farPast, to: farFuture, resolution: .quarterHour)
    #expect(quarters.isEmpty)
}

@Test func quarterRollupOnceComplete() throws {
    let store = try MetricStore(path: ":memory:")
    let host = UUID()
    try store.insert(hostID: host, sample: sample(0, [.load1: 1]))
    try store.insert(hostID: host, sample: sample(899, [.load1: 3]))
    try store.insert(hostID: host, sample: sample(900, [.load1: 50]))
    try store.maintain(now: base.addingTimeInterval(1000))
    let quarters = try store.series(hostID: host, key: .load1, from: farPast, to: farFuture, resolution: .quarterHour)
    #expect(quarters == [SeriesPoint(timestamp: base, avg: 2, min: 1, max: 3)])
}

@Test func maintainIsIdempotent() throws {
    let store = try MetricStore(path: ":memory:")
    let host = UUID()
    try seedThreeMinutes(store, host: host)
    try store.insert(hostID: host, sample: sample(1000, [.cpuPercent: 1]))
    let now = base.addingTimeInterval(1100)

    try store.maintain(now: now)
    let minutes1 = try store.series(hostID: host, key: .cpuPercent, from: farPast, to: farFuture, resolution: .minute)
    let quarters1 = try store.series(hostID: host, key: .cpuPercent, from: farPast, to: farFuture, resolution: .quarterHour)
    try store.maintain(now: now)
    let minutes2 = try store.series(hostID: host, key: .cpuPercent, from: farPast, to: farFuture, resolution: .minute)
    let quarters2 = try store.series(hostID: host, key: .cpuPercent, from: farPast, to: farFuture, resolution: .quarterHour)

    #expect(!minutes1.isEmpty)
    #expect(quarters1.count == 1)
    #expect(minutes1 == minutes2)
    #expect(quarters1 == quarters2)
}

@Test func retentionRelativeToNow() throws {
    let store = try MetricStore(path: ":memory:")
    let host = UUID()
    let now = base.addingTimeInterval(100 * 86400)
    func at(_ ago: TimeInterval, _ v: Double) throws {
        try store.insert(hostID: host, sample: MetricSample(timestamp: now.addingTimeInterval(-ago), values: [.cpuPercent: v]))
    }
    try at(91 * 86400, 1)          // beyond every retention window
    try at(8 * 86400, 2)           // only quarter-hour survives
    try at(25 * 3600, 3)           // minute and quarter-hour survive, raw does not
    try at(3600, 4)                // everything survives
    try at(0, 5)                   // newest bucket, stays raw only

    try store.maintain(now: now)

    let raw = try store.series(hostID: host, key: .cpuPercent, from: farPast, to: farFuture, resolution: .raw)
    #expect(raw.map(\.avg) == [4, 5])
    let minutes = try store.series(hostID: host, key: .cpuPercent, from: farPast, to: farFuture, resolution: .minute)
    #expect(minutes.map(\.avg) == [3, 4])
    let quarters = try store.series(hostID: host, key: .cpuPercent, from: farPast, to: farFuture, resolution: .quarterHour)
    #expect(quarters.map(\.avg) == [2, 3, 4])
}

@Test func resolutionThresholds() {
    #expect(MetricStore.resolution(for: 60) == .raw)
    #expect(MetricStore.resolution(for: 3 * 3600) == .raw)
    #expect(MetricStore.resolution(for: 3 * 3600 + 1) == .minute)
    #expect(MetricStore.resolution(for: 3 * 86400) == .minute)
    #expect(MetricStore.resolution(for: 3 * 86400 + 1) == .quarterHour)
    #expect(MetricStore.resolution(for: 30 * 86400) == .quarterHour)
}

@Test func otherHostOrKeyIsEmpty() throws {
    let store = try MetricStore(path: ":memory:")
    let host = UUID()
    try seedThreeMinutes(store, host: host)
    try store.maintain(now: base.addingTimeInterval(200))
    for resolution in Resolution.allCases {
        #expect(try store.series(hostID: UUID(), key: .cpuPercent, from: farPast, to: farFuture, resolution: resolution).isEmpty)
        #expect(try store.series(hostID: host, key: .gpuTempC, from: farPast, to: farFuture, resolution: resolution).isEmpty)
    }
}

@Test func deleteHostRemovesAllTiers() throws {
    let store = try MetricStore(path: ":memory:")
    let host = UUID(), other = UUID()
    try seedThreeMinutes(store, host: host)
    try seedThreeMinutes(store, host: other)
    try store.maintain(now: base.addingTimeInterval(200))
    try store.deleteHost(host)
    for resolution in [Resolution.raw, .minute] {
        #expect(try store.series(hostID: host, key: .cpuPercent, from: farPast, to: farFuture, resolution: resolution).isEmpty)
        #expect(!(try store.series(hostID: other, key: .cpuPercent, from: farPast, to: farFuture, resolution: resolution).isEmpty))
    }
}

@Test func concurrentInserts() async throws {
    let store = try MetricStore(path: ":memory:")
    let host = UUID()
    try await withThrowingTaskGroup(of: Void.self) { group in
        for t in 0..<8 {
            group.addTask {
                for i in 0..<50 {
                    try store.insert(hostID: host, sample: sample(Double(t * 1000 + i), [.cpuPercent: Double(i), .memPercent: 1]))
                }
            }
        }
        try await group.waitForAll()
    }
    let all = try store.series(hostID: host, key: .cpuPercent, from: farPast, to: farFuture, resolution: .raw)
    #expect(all.count == 400)
    #expect(all.map(\.timestamp) == all.map(\.timestamp).sorted())
}

@Test func fileBackedReopens() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("RackStoreTests-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let path = dir.appendingPathComponent("metrics.sqlite").path
    let host = UUID()

    do {
        let store = try MetricStore(path: path)
        try seedThreeMinutes(store, host: host)
        try store.maintain(now: base.addingTimeInterval(200))
    }

    let reopened = try MetricStore(path: path)
    let raw = try reopened.series(hostID: host, key: .cpuPercent, from: farPast, to: farFuture, resolution: .raw)
    #expect(raw.count == 37)
    let minutes = try reopened.series(hostID: host, key: .cpuPercent, from: farPast, to: farFuture, resolution: .minute)
    #expect(minutes.count == 3)
}

@Test func openFailureThrows() {
    #expect(throws: MetricStoreError.self) {
        _ = try MetricStore(path: "/nonexistent-dir-\(UUID().uuidString)/x.sqlite")
    }
}

@Test func offlineHostLastBucketRollsUp() throws {
    let store = try MetricStore(path: ":memory:")
    let host = UUID()
    let base = Date(timeIntervalSince1970: 1_800_000_000 - 1_800_000_000.truncatingRemainder(dividingBy: 900))
    // One minute of samples, then the host goes silent.
    for i in 0..<12 {
        try store.insert(hostID: host, sample: MetricSample(timestamp: base.addingTimeInterval(Double(i) * 5), values: [.cpuPercent: 10]))
    }
    try store.maintain(now: base.addingTimeInterval(30))     // bucket still filling
    #expect(try store.series(hostID: host, key: .cpuPercent, from: base, to: base.addingTimeInterval(900), resolution: .minute).isEmpty)
    try store.maintain(now: base.addingTimeInterval(3600))   // long after, no newer samples
    let minutes = try store.series(hostID: host, key: .cpuPercent, from: base, to: base.addingTimeInterval(900), resolution: .minute)
    #expect(minutes == [SeriesPoint(timestamp: base, avg: 10, min: 10, max: 10)])
    let quarters = try store.series(hostID: host, key: .cpuPercent, from: base, to: base.addingTimeInterval(900), resolution: .quarterHour)
    #expect(quarters.count == 1)
}
