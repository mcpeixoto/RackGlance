import Foundation
import Testing
@testable import RackCore

@Test func bytesPerSecondUsesDecimalUnits() {
    #expect(Formatting.bytesPerSecond(0) == "0 B/s")
    #expect(Formatting.bytesPerSecond(512) == "512 B/s")
    #expect(Formatting.bytesPerSecond(1_500) == "1.5 KB/s")
    #expect(Formatting.bytesPerSecond(12_300_000) == "12.3 MB/s")
    #expect(Formatting.bytesPerSecond(123_400_000) == "123 MB/s")
    #expect(Formatting.bytesPerSecond(2_000_000_000) == "2.0 GB/s")
}

@Test func bytesNeverPrintsFourDigitMantissa() {
    #expect(Formatting.bytes(999_960) == "1.0 MB")
    #expect(Formatting.bytes(999) == "999 B")
}

@Test func bytesHandlesBadInput() {
    #expect(Formatting.bytesPerSecond(.nan) == "-")
    #expect(Formatting.bytesPerSecond(.infinity) == "-")
    #expect(Formatting.bytesPerSecond(-5) == "0 B/s")
    #expect(Formatting.bytes(Double.greatestFiniteMagnitude).hasSuffix("PB"))
}

@Test func percentRoundsToWhole() {
    #expect(Formatting.percent(87.4) == "87%")
    #expect(Formatting.percent(87.6) == "88%")
    #expect(Formatting.percent(0) == "0%")
    #expect(Formatting.percent(.nan) == "-")
}

@Test func uptimeShowsTwoUnits() {
    #expect(Formatting.uptime(10 * 86_400 + 4 * 3600 + 59) == "10d 4h")
    #expect(Formatting.uptime(4 * 3600 + 12 * 60) == "4h 12m")
    #expect(Formatting.uptime(12 * 60 + 5) == "12m")
    #expect(Formatting.uptime(45) == "45s")
    #expect(Formatting.uptime(-1) == "-")
    #expect(Formatting.uptime(.infinity) == "-")
    #expect(!Formatting.uptime(1e300).isEmpty)
}

@Test func relativeLastSeen() {
    let now = Date(timeIntervalSince1970: 1_000_000)
    #expect(Formatting.relative(now.addingTimeInterval(-12), now: now) == "12 s ago")
    #expect(Formatting.relative(now.addingTimeInterval(-185), now: now) == "3 min ago")
    #expect(Formatting.relative(now.addingTimeInterval(-7300), now: now) == "2 h ago")
    #expect(Formatting.relative(now.addingTimeInterval(-4 * 86_400), now: now) == "4 d ago")
    #expect(Formatting.relative(now, now: now) == "just now")
    #expect(Formatting.relative(now.addingTimeInterval(30), now: now) == "just now")
    #expect(Formatting.relative(.distantPast, now: .distantFuture).hasSuffix("d ago"))
}

@Test func loadAndTemperature() {
    #expect(Formatting.load(1.254) == "1.25")
    #expect(Formatting.load(.nan) == "-")
    #expect(Formatting.temperature(64.4) == "64°C")
}
