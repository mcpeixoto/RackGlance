import Foundation
import Testing
@testable import RackCore

@Test func parsesVRServerFrame() throws {
    let snaps = try FixtureLoader.snapshots("vrserver")
    #expect(snaps.count == 3)
    let s = try #require(snaps.first)
    #expect(s.timestamp == Date(timeIntervalSince1970: 1795867583))

    let host = try #require(s.host)
    #expect(host.kernel == "Linux 7.0.0-43-generic")
    #expect(host.hostname == "vrserver")
    #expect(host.arch == "x86_64")
    #expect(host.cores == 12)
    #expect(host.uptime == 912234.05)

    #expect(s.cpu == CPUCounters(user: 24635189, nice: 305417737, system: 28582242, idle: 703552169,
                                 iowait: 23800626, irq: 0, softirq: 514361, steal: 0))
    #expect(s.mem == MemInfo(totalKB: 32706412, availableKB: 16963652, swapTotalKB: 33554424, swapFreeKB: 28085152))
    #expect(s.load == LoadAvg(one: 80.24, five: 80.43, fifteen: 64.63))
    #expect(snaps[1].load?.one == 78.70)

    #expect(s.net.count == 21)
    #expect(s.net.first(where: { $0.interface == "eno2" }) == NetCounters(interface: "eno2", rxBytes: 234320066179, txBytes: 23171457361))
    #expect(s.net.contains { $0.interface == "br-2ae605a5ac88" && $0.txBytes == 82991 })

    #expect(s.diskIO.map(\.device) == ["sda", "nvme0n1", "sdb"])
    #expect(s.diskIO[1] == DiskIOCounters(device: "nvme0n1", sectorsRead: 754103268, sectorsWritten: 4080419602))

    #expect(s.filesystems.count == 6)
    #expect(s.filesystems[0] == Filesystem(device: "/dev/nvme0n1p2", mount: "/", sizeKB: 243937628, usedKB: 198000772, availableKB: 33472680))
    #expect(s.filesystems.last?.mount == "/media/user/Elements")

    let gpu = try #require(s.gpus.first)
    #expect(s.gpus.count == 1)
    #expect(gpu == GPUStat(index: 0, name: "NVIDIA GeForce GTX 1660 Ti", utilization: 0, memoryUsedMB: 1318,
                           memoryTotalMB: 6144, temperatureC: 55, powerW: 10.20))

    #expect(s.runners.count == 85)
    #expect(s.runners.filter(\.busy).count == 7)
    #expect(s.runners.first == RunnerStatus(name: "repo1", busy: false, uptime: 894432))
    // repo25's Worker lives under bin.2.338.2/, its Listener under bin/: still one runner.
    #expect(s.runners.filter { $0.name == "repo25" } == [RunnerStatus(name: "repo25", busy: true, uptime: 62695)])

    #expect(s.containers?.count == 5)
    #expect(s.containers?.first?.name == "app1")
    #expect(s.containers?.first?.memUsedBytes == 188.7 * mib)
    #expect(s.failedUnits == [FailedUnit(unit: "apport-autoreport.service",
                                         description: "Process error reports when automatic reporting is enabled")])
}

@Test func parsesVPSFrameWithDocker() throws {
    let snaps = try FixtureLoader.snapshots("vps")
    #expect(snaps.count == 3)
    let s = snaps[0]
    #expect(s.host?.cores == 8)
    #expect(s.host?.kernel == "Linux 6.8.0-147-generic")
    #expect(s.load == LoadAvg(one: 11.73, five: 10.41, fifteen: 10.36))
    #expect(s.gpus.isEmpty)
    #expect(s.runners.isEmpty)
    #expect(s.diskIO == [DiskIOCounters(device: "sda", sectorsRead: 1399653889, sectorsWritten: 2454392668)])
    #expect(s.filesystems.map(\.mount) == ["/", "/boot", "/boot/efi"])

    let containers = try #require(s.containers)
    #expect(containers.count == 96)
    #expect(containers.filter { $0.state == "running" }.count == 87)
    #expect(containers.filter { $0.state == "exited" }.count == 9)
    #expect(containers.filter { $0.cpuPercent != nil }.count == 87)
    let first = containers[0]
    #expect(first.id == "348f83c7c158")
    #expect(first.name == "app1")
    #expect(first.status == "Up 2 minutes (healthy)")
    #expect(first.cpuPercent == 0.30)
    #expect(first.memUsedBytes == 261.1 * mib)
    #expect(first.memPercent == 6.37)
    #expect(containers[1].memUsedBytes == 2.094 * mib)
    #expect(containers.first { $0.state == "exited" }?.cpuPercent == nil)

    // The section was printed but systemd had nothing failed.
    #expect(s.failedUnits == [])
}

@Test func parsesGamingMachineFrameWithOldGPU() throws {
    let snaps = try FixtureLoader.snapshots("gamingmachine")
    #expect(snaps.count == 2)
    let s = snaps[0]
    #expect(s.host?.cores == 6)
    #expect(s.host?.uptime == 2832.28)
    #expect(s.containers == nil)
    #expect(s.runners.isEmpty)
    #expect(s.net.map(\.interface) == ["lo", "tun0", "enp2s0", "docker0"])
    #expect(s.diskIO.count == 5)

    let gpu = try #require(s.gpus.first)
    #expect(gpu.name == "NVIDIA GeForce GTX 760")
    #expect(gpu.utilization == nil)
    #expect(gpu.powerW == nil)
    #expect(gpu.memoryUsedMB == 57)
    #expect(gpu.memoryTotalMB == 1998)
    #expect(gpu.temperatureC == 32)

    let units = try #require(s.failedUnits)
    #expect(units.count == 7)
    #expect(units[0] == FailedUnit(unit: "mnt-Old-Disk.mount", description: "/mnt/Old-Disk"))
    #expect(units[5].description == "Syncthing - Open Source Continuous File Synchronization for sncthing")
}

@Test func emptySectionsAreEmptyNotAbsent() throws {
    let s = try #require(FrameParser.parse("@@begin 10\n@@docker\n@@dockerstats\n@@units\n@@end"))
    #expect(s.containers == [])
    #expect(s.failedUnits == [])
    let fast = try #require(FrameParser.parse("@@begin 10\n@@load\n1 2 3\n@@end"))
    #expect(fast.containers == nil)
    #expect(fast.failedUnits == nil)
}

@Test func missingOrBadBeginGivesNil() {
    #expect(FrameParser.parse("") == nil)
    #expect(FrameParser.parse("@@host\nLinux a 1 x\n@@end") == nil)
    #expect(FrameParser.parse("@@begin soon\n@@end") == nil)
    #expect(FrameParser.parse("@@begin\n@@end") == nil)
}

@Test func malformedLinesAreSkipped() throws {
    let frame = """
    @@begin 1700000000
    @@host
    Linux
    many
    @@stat
    cpu  a b c
    @@mem
    MemTotal: lots kB
    @@load
    1.0 nope
    @@net
    eth0:123 4
    nocolon 1 2 3 4 5 6 7 8 9
    eth1:100 0 0 0 0 0 0 0 200 0 0 0 0 0 0 0
    @@diskio
    sda x y
    sdb 10 20
    @@df
    /dev/sda1 1 2
    /dev/sdb1 100 50 50 50% /mnt/My Disk
    @@gpu
    zero, broken
    1, Card, garbage, , 100, 40,
    @@runner
    abc /x/bin/Runner.Listener
    10 /no/runner/here
    5 /Runner.Listener
    @@docker
    onlyid
    abc\tweb\trunning\tUp
    @@dockerstats
    abc\t--\t-- / --\t--
    @@units
    short line
    @@mystery
    whatever
    @@end
    """
    let s = try #require(FrameParser.parse(frame))
    #expect(s.timestamp == Date(timeIntervalSince1970: 1700000000))
    #expect(s.host == nil)
    #expect(s.cpu == nil)
    #expect(s.mem == nil)
    #expect(s.load == nil)
    #expect(s.net == [NetCounters(interface: "eth1", rxBytes: 100, txBytes: 200)])
    #expect(s.diskIO == [DiskIOCounters(device: "sdb", sectorsRead: 10, sectorsWritten: 20)])
    #expect(s.filesystems == [Filesystem(device: "/dev/sdb1", mount: "/mnt/My Disk", sizeKB: 100, usedKB: 50, availableKB: 50)])
    #expect(s.gpus == [GPUStat(index: 1, name: "Card", utilization: nil, memoryUsedMB: nil, memoryTotalMB: 100, temperatureC: 40, powerW: nil)])
    #expect(s.runners.isEmpty)
    #expect(s.containers == [Container(id: "abc", name: "web", state: "running", status: "Up")])
    #expect(s.failedUnits == [])
}

@Test func shortCPULineIsPaddedWithZeros() throws {
    let s = try #require(FrameParser.parse("@@begin 1\n@@stat\ncpu 1 2 3 4\n@@end"))
    #expect(s.cpu == CPUCounters(user: 1, nice: 2, system: 3, idle: 4, iowait: 0, irq: 0, softirq: 0, steal: 0))
}

@Test func runnerWithoutListenerStillCounts() throws {
    let s = try #require(FrameParser.parse("@@begin 1\n@@runner\n42 /r/a/bin.2.1.0/Runner.Worker\n@@end"))
    #expect(s.runners == [RunnerStatus(name: "a", busy: true, uptime: 42)])
}

private let mib: Double = 1024 * 1024
private let byteSizeCases: [(String, Double)] = [
    ("261.1MiB", 261.1 * mib),
    ("4GiB", 4 * 1024 * mib),
    ("872KiB", 872 * 1024),
    ("1.5kB", 1500),
    ("12B", 12),
    ("1.2GB", 1.2e9),
    ("3MB", 3e6),
]

@Test(arguments: byteSizeCases)
func parsesByteSizes(text: String, bytes: Double) {
    #expect(FrameParser.parseByteSize(text) == bytes)
}

@Test(arguments: ["", "--", "MiB", "12XB", "abc"])
func rejectsBadByteSizes(text: String) {
    #expect(FrameParser.parseByteSize(text) == nil)
}

@Test func parserSurvivesTruncatedFixtureFrames() throws {
    // Every prefix-truncation of a real frame must parse without crashing.
    let frame = try #require(try FixtureLoader.frames("gamingmachine").first)
    let bytes = Array(frame.utf8)
    for end in stride(from: 0, through: bytes.count, by: 3) {
        _ = FrameParser.parse(String(decoding: bytes[..<end], as: UTF8.self))
    }
}

@Test func unitNamesAreUnescaped() {
    #expect(FrameParser.unescapeUnitName(#"mnt-Old\x2dDisk.mount"#) == "mnt-Old-Disk.mount")
    #expect(FrameParser.unescapeUnitName("fail2ban.service") == "fail2ban.service")
    #expect(FrameParser.unescapeUnitName(#"bad\xZZ.service"#) == #"bad\xZZ.service"#)
    let frame = "@@begin 1\n@@units\nmnt-Old\\x2dDisk.mount loaded failed failed /mnt/Old-Disk\n@@end"
    #expect(FrameParser.parse(frame)?.failedUnits?.first?.unit == "mnt-Old-Disk.mount")
}
