import Foundation
import Testing
@testable import RackCore

// Shapes taken from the collector on a GTX 1660 Ti host and a GTX 760 host (old driver);
// process names replaced with generic ones.
private let newFrame = """
@@begin 1795867583
@@mem
MemTotal:       32706412 kB
MemAvailable:   16963652 kB
Buffers:          812344 kB
Cached:         14120988 kB
SwapTotal:      33554424 kB
SwapFree:       28085152 kB
SReclaimable:    1203120 kB
Shmem:            402112 kB
@@gpu
0, NVIDIA GeForce GTX 1660 Ti, 37, 1318, 6144, 55, 10.20, 120.00, [N/A], GPU-00000000-1111-2222-3333-444444444444
@@gpuproc
GPU-00000000-1111-2222-3333-444444444444, 4242, /usr/bin/python3, 1210
GPU-00000000-1111-2222-3333-444444444444, 977, /opt/app/bin/worker, with, commas, 96
GPU-00000000-1111-2222-3333-444444444444, [N/A], [N/A], [N/A]
@@topmem
4034920  1201 postgres
2900160  4242 python3
 290012   812 tmux: server
garbage line here
     12
@@end
"""

private let oldDriverFrame = """
@@begin 1795867600
@@gpu
0, NVIDIA GeForce GTX 760, [N/A], 74, 1998, 31, [N/A], [N/A], 29, GPU-aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee
@@gpuproc
GPU-aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee, [N/A], [N/A], [N/A]
@@end
"""

@Test func parsesExtendedMemInfo() throws {
    let s = try #require(FrameParser.parse(newFrame))
    let mem = try #require(s.mem)
    #expect(mem.buffersKB == 812344)
    #expect(mem.cachedKB == 14120988)
    #expect(mem.sReclaimableKB == 1203120)
    #expect(mem.shmemKB == 402112)
    #expect(mem.usedBytes == Double(32706412 - 16963652) * 1024)
    // buff/cache like procps: buffers + cached + SReclaimable - Shmem.
    #expect(mem.cacheBytes == Double(812344 + 14120988 + 1203120 - 402112) * 1024)
    #expect(mem.swapUsedBytes == Double(33554424 - 28085152) * 1024)
}

@Test func oldMemSectionHasNoCache() throws {
    let s = try #require(FrameParser.parse("@@begin 1\n@@mem\nMemTotal: 1000 kB\nMemAvailable: 1200 kB\n@@end"))
    let mem = try #require(s.mem)
    #expect(mem.cachedKB == nil)
    #expect(mem.cacheBytes == nil)
    // A kernel that reports more available than total must not underflow.
    #expect(mem.usedBytes == 0)
    #expect(mem.swapUsedBytes == 0)
    let m = MetricsDeriver.derive(previous: nil, current: s)
    #expect(m.values[.memPercent] == 0)
    #expect(m.values[.memCacheBytes] == nil)
}

@Test func parsesExtendedGPUColumns() throws {
    let s = try #require(FrameParser.parse(newFrame))
    let gpu = try #require(s.gpus.first)
    #expect(gpu.powerLimitW == 120)
    #expect(gpu.fanPercent == nil)
    #expect(gpu.uuid == "GPU-00000000-1111-2222-3333-444444444444")
    #expect(gpu.shortName == "GTX 1660 Ti")
    #expect(gpu.memoryFraction == 1318.0 / 6144)

    let old = try #require(FrameParser.parse(oldDriverFrame)?.gpus.first)
    #expect(old.utilization == nil)
    #expect(old.powerW == nil)
    #expect(old.powerLimitW == nil)
    #expect(old.fanPercent == 29)
    #expect(old.memoryUsedMB == 74)
    #expect(old.shortName == "GTX 760")
}

@Test func sevenColumnGPULineStillParses() {
    let gpu = FrameParser.parseGPU("1, Tesla T4, 5, 100, 15360, 40, 30.5")
    #expect(gpu == GPUStat(index: 1, name: "Tesla T4", utilization: 5, memoryUsedMB: 100, memoryTotalMB: 15360,
                           temperatureC: 40, powerW: 30.5))
    #expect(gpu?.shortName == "Tesla T4")
    #expect(GPUStat(index: 0, name: "NVIDIA RTX A4000", utilization: nil, memoryUsedMB: nil, memoryTotalMB: nil,
                    temperatureC: nil, powerW: nil).shortName == "RTX A4000")
}

@Test func parsesGPUProcesses() throws {
    let s = try #require(FrameParser.parse(newFrame))
    let procs = try #require(s.gpuProcesses)
    #expect(procs.count == 2)
    #expect(procs[0] == GPUProcess(gpuUUID: "GPU-00000000-1111-2222-3333-444444444444", pid: 4242,
                                   name: "/usr/bin/python3", usedMemoryMB: 1210))
    #expect(procs[1].name == "/opt/app/bin/worker, with, commas")
    #expect(procs[1].usedMemoryMB == 96)

    // Old drivers list a row per process with every field but the uuid unknown.
    let old = try #require(FrameParser.parse(oldDriverFrame))
    #expect(old.gpuProcesses == [])
    // Fast ticks carry no section at all.
    #expect(FrameParser.parse("@@begin 1\n@@end")?.gpuProcesses == nil)
    #expect(FrameParser.parse("@@begin 1\n@@end")?.topMemory == nil)
}

@Test func parsesTopMemory() throws {
    let s = try #require(FrameParser.parse(newFrame))
    let top = try #require(s.topMemory)
    #expect(top == [
        TopProcess(pid: 1201, name: "postgres", rssKB: 4034920),
        TopProcess(pid: 4242, name: "python3", rssKB: 2900160),
        TopProcess(pid: 812, name: "tmux: server", rssKB: 290012),
    ])
    #expect(top[0].rssBytes == 4034920 * 1024)
}

@Test func derivesAbsoluteMemoryAndVRAM() throws {
    let s = try #require(FrameParser.parse(newFrame))
    let m = MetricsDeriver.derive(previous: nil, current: s)
    #expect(m.values[.memCacheBytes] == Double(812344 + 14120988 + 1203120 - 402112) * 1024)
    #expect(m.values[.gpuMemUsedMB] == 1318)

    var two = s
    two.gpus.append(GPUStat(index: 1, name: "B", utilization: nil, memoryUsedMB: 500, memoryTotalMB: 1000,
                            temperatureC: nil, powerW: nil))
    #expect(MetricsDeriver.derive(previous: nil, current: two).values[.gpuMemUsedMB] == 1818)
    #expect(MetricsDeriver.derive(previous: nil, current: Snapshot(timestamp: s.timestamp)).values[.gpuMemUsedMB] == nil)
}

@Test func byteKeysAreNotAlertable() {
    #expect(!MetricKey.alertable.contains(.memCacheBytes))
    #expect(!MetricKey.alertable.contains(.gpuMemUsedMB))
    #expect(MetricKey.alertable.contains(.memPercent))
    #expect(MetricKey.alertable.count == MetricKey.allCases.count - 2)
}

@Test func formatsMemory() {
    let gib = 1024.0 * 1024 * 1024
    #expect(Formatting.memoryPair(used: 15.0 * gib, total: 31.2 * gib) == "15.0 / 31.2 GB")
    #expect(Formatting.memoryPair(used: 1318 * 1024 * 1024, total: 6144 * 1024 * 1024) == "1.3 / 6.0 GB")
    #expect(Formatting.memoryPair(used: 74 * 1024 * 1024, total: 1998 * 1024 * 1024) == "74 MB / 2.0 GB")
    #expect(Formatting.memoryPair(used: 9 * 1024 * 1024, total: 6144 * 1024 * 1024) == "9 MB / 6.0 GB")
    #expect(Formatting.memoryPair(used: 0, total: 6144 * 1024 * 1024) == "0 / 6.0 GB")
    #expect(Formatting.memoryPair(used: 200 * 1024 * 1024, total: 512 * 1024 * 1024) == "200 / 512 MB")
    #expect(Formatting.memoryPair(used: 300 * gib, total: 512 * gib) == "300 / 512 GB")
    #expect(Formatting.memoryPair(used: -5, total: .nan) == Formatting.placeholder)
    #expect(Formatting.memory(3.4 * gib) == "3.4 GB")
    #expect(Formatting.memory(512 * 1024 * 1024) == "512 MB")
    #expect(Formatting.memory(0) == "0 B")
    #expect(Formatting.memory(.infinity) == Formatting.placeholder)
    #expect(Formatting.watts(10.36) == "10.4 W")
    #expect(Formatting.watts(250) == "250 W")
}

@Test func collectorEmitsNewSectionsReadOnly() throws {
    let url = try #require(Bundle.module.url(forResource: "collector", withExtension: "sh"))
    let script = try String(contentsOf: url, encoding: .utf8)
    #expect(script.contains("Buffers|Cached|SReclaimable|Shmem"))
    #expect(script.contains("power.draw,power.limit,fan.speed,uuid"))
    #expect(script.contains("@@gpuproc"))
    #expect(script.contains("@@topmem"))
    // The extended GPU query must keep the original one as a fallback for strict old drivers.
    #expect(script.contains("|| nvidia-smi --query-gpu=index,name,utilization.gpu,memory.used,memory.total,temperature.gpu,power.draw --format"))
}

@Test func parsesGroupedTopMemory() throws {
    let frame = """
    @@begin 1
    @@topmem
    3236000 8 4165227 hardlink
    4034920 1 1201 postgres
    290012 2 812 tmux: server
    @@end
    """
    let top = try #require(FrameParser.parse(frame)?.topMemory)
    #expect(top == [
        TopProcess(pid: 4165227, name: "hardlink", rssKB: 3236000, count: 8),
        TopProcess(pid: 1201, name: "postgres", rssKB: 4034920, count: 1),
        TopProcess(pid: 812, name: "tmux: server", rssKB: 290012, count: 2),
    ])
}

@Test func collectorGroupsProcessesByName() throws {
    // The @@topmem pipeline from collector.sh, fed a fake ps listing.
    let script = try String(contentsOf: try #require(Bundle.module.url(forResource: "collector", withExtension: "sh")), encoding: .utf8)
    let lines = script.components(separatedBy: "\n")
    let start = try #require(lines.firstIndex { $0.contains("ps -eo rss=,pid=,comm=") })
    let end = try #require(lines[start...].firstIndex { $0.contains("head -n 8") })
    let pipeline = lines[start...end].joined(separator: "\n")
        .replacingOccurrences(of: "ps -eo rss=,pid=,comm= 2>/dev/null", with: "cat")
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/bin/sh")
    p.arguments = ["-c", pipeline]
    let input = Pipe(), output = Pipe()
    p.standardInput = input; p.standardOutput = output
    try p.run()
    input.fileHandleForWriting.write(Data("  100  11 hardlink\n  300  12 hardlink\n  250  13 tmux: server\n".utf8))
    try input.fileHandleForWriting.close()
    p.waitUntilExit()
    let out = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    #expect(out == "400 2 12 hardlink\n250 1 13 tmux: server\n")
}
