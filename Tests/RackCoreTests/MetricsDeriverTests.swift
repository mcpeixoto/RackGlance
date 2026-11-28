import Foundation
import Testing
@testable import RackCore

private let rateKeys: [MetricKey] = [.cpuPercent, .netRxBps, .netTxBps, .diskReadBps, .diskWriteBps]

@Test(arguments: FixtureLoader.hosts)
func consecutiveFixtureFramesGiveSaneRates(host: String) throws {
    let snaps = try FixtureLoader.snapshots(host)
    for (prev, cur) in zip(snaps, snaps.dropFirst()) {
        let m = MetricsDeriver.derive(previous: prev, current: cur)
        #expect(m.timestamp == cur.timestamp)
        let cpu = try #require(m.values[.cpuPercent])
        #expect((0...100).contains(cpu))
        let rx = try #require(m.values[.netRxBps])
        let tx = try #require(m.values[.netTxBps])
        #expect(rx >= 0 && tx >= 0)
        #expect(try #require(m.values[.diskReadBps]) >= 0)
        #expect(try #require(m.values[.diskWriteBps]) >= 0)
        #expect((0...100).contains(try #require(m.values[.memPercent])))
        #expect((0...100).contains(try #require(m.values[.diskUsedMaxPercent])))
    }
}

@Test func vrserverFirstToSecondFrameValues() throws {
    let snaps = try FixtureLoader.snapshots("vrserver")
    let m = MetricsDeriver.derive(previous: snaps[0], current: snaps[1])
    let p = try #require(snaps[0].cpu), c = try #require(snaps[1].cpu)
    let dIdle = Double(c.idleAll - p.idleAll), dTotal = Double(c.total - p.total)
    let expectedCPU: Double = 100 * (1 - dIdle / dTotal)
    #expect(m.values[.cpuPercent] == expectedCPU)
    #expect(m.values[.load1] == 78.70)
    #expect(m.values[.loadPerCore] == 78.70 / 12.0)
    #expect(m.values[.gpuPercent] != nil)
    #expect(m.values[.gpuMemPercent] != nil)
    #expect(m.values[.gpuTempC] != nil)
    #expect(m.values[.runnersBusy] != nil)
    // sdb1 at 96% is the fullest filesystem.
    let used: Double = 1870911488, avail: Double = 82591744
    let expectedDisk: Double = 100 * used / (used + avail)
    let disk: Double = m.values[.diskUsedMaxPercent] ?? 0
    #expect(abs(disk - expectedDisk) < 1e-9)

    // Only eno2 and wlo1 count; docker0, br-*, veth* and lo are excluded.
    let dt = snaps[1].timestamp.timeIntervalSince(snaps[0].timestamp)
    func rx(_ s: Snapshot) -> Double {
        s.net.filter { ["eno2", "wlo1"].contains($0.interface) }.reduce(0) { $0 + Double($1.rxBytes) }
    }
    let expectedRx: Double = (rx(snaps[1]) - rx(snaps[0])) / dt
    let gotRx: Double = m.values[.netRxBps] ?? -1
    #expect(abs(gotRx - expectedRx) < 1e-6)
}

@Test func runnerCountMatchesFrame() throws {
    let snaps = try FixtureLoader.snapshots("vrserver")
    let m = MetricsDeriver.derive(previous: nil, current: snaps[0])
    #expect(m.values[.runnersBusy] == 7)
}

@Test func gamingMachineOldGPUOmitsUtilizationButKeepsMemory() throws {
    let snaps = try FixtureLoader.snapshots("gamingmachine")
    let m = MetricsDeriver.derive(previous: snaps[0], current: snaps[1])
    #expect(m.values[.gpuPercent] == nil)
    #expect(m.values[.gpuMemPercent] != nil)
    #expect(m.values[.gpuTempC] != nil)
    #expect(m.values[.runnersBusy] == nil)
}

@Test(arguments: FixtureLoader.hosts)
func noPreviousOmitsRatesButKeepsGauges(host: String) throws {
    let s = try #require(try FixtureLoader.snapshots(host).first)
    let m = MetricsDeriver.derive(previous: nil, current: s)
    for key in rateKeys { #expect(m.values[key] == nil, "\(key)") }
    #expect(m.values[.memPercent] != nil)
    #expect(m.values[.swapPercent] != nil)
    #expect(m.values[.load1] != nil)
    #expect(m.values[.load5] != nil)
    #expect(m.values[.load15] != nil)
    #expect(m.values[.loadPerCore] != nil)
}

@Test func countersGoingBackwardsOmitRates() throws {
    let snaps = try FixtureLoader.snapshots("vps")
    // Reversing the frames moves the clock forward but every counter backwards, as after a reboot.
    var rebooted = snaps[0]
    rebooted.timestamp = snaps[1].timestamp.addingTimeInterval(5)
    let m = MetricsDeriver.derive(previous: snaps[1], current: rebooted)
    for key in rateKeys { #expect(m.values[key] == nil, "\(key)") }
    #expect(m.values[.memPercent] != nil)
}

@Test func nonPositiveDtOmitsRates() throws {
    let snaps = try FixtureLoader.snapshots("vps")
    var same = snaps[1]
    same.timestamp = snaps[0].timestamp
    let m = MetricsDeriver.derive(previous: snaps[0], current: same)
    for key in rateKeys { #expect(m.values[key] == nil, "\(key)") }
    #expect(m.values[.load1] != nil)
}

@Test func syntheticRatesAreExact() {
    let t0 = Date(timeIntervalSince1970: 1000)
    let a = Snapshot(timestamp: t0,
                     cpu: CPUCounters(user: 100, nice: 0, system: 0, idle: 900, iowait: 0, irq: 0, softirq: 0, steal: 0),
                     mem: MemInfo(totalKB: 1000, availableKB: 250, swapTotalKB: 0, swapFreeKB: 0),
                     net: [NetCounters(interface: "eth0", rxBytes: 1000, txBytes: 0),
                           NetCounters(interface: "docker0", rxBytes: 0, txBytes: 0),
                           NetCounters(interface: "wg0", rxBytes: 0, txBytes: 0)],
                     diskIO: [DiskIOCounters(device: "sda", sectorsRead: 0, sectorsWritten: 10)])
    let b = Snapshot(timestamp: t0.addingTimeInterval(10),
                     cpu: CPUCounters(user: 150, nice: 0, system: 0, idle: 950, iowait: 0, irq: 0, softirq: 0, steal: 0),
                     mem: MemInfo(totalKB: 1000, availableKB: 250, swapTotalKB: 0, swapFreeKB: 0),
                     net: [NetCounters(interface: "eth0", rxBytes: 2000, txBytes: 500),
                           NetCounters(interface: "docker0", rxBytes: 99999, txBytes: 99999),
                           NetCounters(interface: "wg0", rxBytes: 1000, txBytes: 0)],
                     diskIO: [DiskIOCounters(device: "sda", sectorsRead: 20, sectorsWritten: 30)])
    let m = MetricsDeriver.derive(previous: a, current: b)
    #expect(m.values[.cpuPercent] == 50)
    #expect(m.values[.memPercent] == 75)
    #expect(m.values[.swapPercent] == 0)
    #expect(m.values[.netRxBps] == 200)
    #expect(m.values[.netTxBps] == 50)
    #expect(m.values[.diskReadBps] == 1024)
    #expect(m.values[.diskWriteBps] == 1024)
    // Inputs that are absent produce no key at all.
    #expect(m.values[.load1] == nil)
    #expect(m.values[.loadPerCore] == nil)
    #expect(m.values[.gpuPercent] == nil)
    #expect(m.values[.diskUsedMaxPercent] == nil)
    #expect(m.values[.runnersBusy] == nil)
}

private let interfaceCases: [(String, Bool)] = [
    ("eth0", true), ("eno2", true), ("enp2s0", true), ("wlo1", true), ("wg0", true), ("bond0", true),
    ("lo", false), ("docker0", false), ("br-2ae605a5ac88", false), ("veth8cca5aa", false), ("virbr0", false),
    ("tun0", false), ("tap0", false), ("cni0", false), ("flannel.1", false), ("cali123", false), ("vxlan.calico", false),
    ("", false),
]

@Test(arguments: interfaceCases)
func physicalInterfaceFilter(name: String, physical: Bool) {
    #expect(MetricsDeriver.isPhysicalInterface(name) == physical)
}
