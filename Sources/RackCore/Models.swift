import Foundation

/// A host the user wants to watch. Auth is entirely the user's ssh config: `sshTarget` is
/// whatever they would type after `ssh` (an alias from ~/.ssh/config, or user@host).
public struct HostConfig: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var name: String
    public var sshTarget: String
    /// Seconds between samples on the host side.
    public var interval: Int
    /// Docker and systemd are sampled every `slowEvery` ticks because `docker stats` is expensive.
    public var slowEvery: Int
    public var enabled: Bool

    public init(id: UUID = UUID(), name: String, sshTarget: String, interval: Int = 5, slowEvery: Int = 6, enabled: Bool = true) {
        self.id = id; self.name = name; self.sshTarget = sshTarget
        self.interval = interval; self.slowEvery = slowEvery; self.enabled = enabled
    }
}

// MARK: - Raw counters, exactly as parsed from one collector frame

public struct HostInfo: Hashable, Sendable {
    public var kernel: String      // "Linux 7.0.0-43-generic"
    public var hostname: String
    public var arch: String
    public var cores: Int
    public var uptime: TimeInterval
    public init(kernel: String, hostname: String, arch: String, cores: Int, uptime: TimeInterval) {
        self.kernel = kernel; self.hostname = hostname; self.arch = arch; self.cores = cores; self.uptime = uptime
    }
}

/// Aggregate `cpu` line of /proc/stat, in jiffies.
public struct CPUCounters: Hashable, Sendable {
    public var user, nice, system, idle, iowait, irq, softirq, steal: UInt64
    public init(user: UInt64, nice: UInt64, system: UInt64, idle: UInt64, iowait: UInt64, irq: UInt64, softirq: UInt64, steal: UInt64) {
        self.user = user; self.nice = nice; self.system = system; self.idle = idle
        self.iowait = iowait; self.irq = irq; self.softirq = softirq; self.steal = steal
    }
    public var idleAll: UInt64 { idle + iowait }
    public var total: UInt64 { user + nice + system + idle + iowait + irq + softirq + steal }
}

public struct MemInfo: Hashable, Sendable {
    public var totalKB, availableKB, swapTotalKB, swapFreeKB: UInt64
    /// nil when the collector predates these keys (or the kernel lacks them).
    public var buffersKB, cachedKB, sReclaimableKB, shmemKB: UInt64?
    public init(totalKB: UInt64, availableKB: UInt64, swapTotalKB: UInt64, swapFreeKB: UInt64,
                buffersKB: UInt64? = nil, cachedKB: UInt64? = nil, sReclaimableKB: UInt64? = nil, shmemKB: UInt64? = nil) {
        self.totalKB = totalKB; self.availableKB = availableKB; self.swapTotalKB = swapTotalKB; self.swapFreeKB = swapFreeKB
        self.buffersKB = buffersKB; self.cachedKB = cachedKB; self.sReclaimableKB = sReclaimableKB; self.shmemKB = shmemKB
    }

    public var totalBytes: Double { Double(totalKB) * 1024 }
    /// What `free` calls used since procps 4: everything the kernel could not hand out right now.
    public var usedBytes: Double { Double(totalKB.saturatingSub(availableKB)) * 1024 }
    public var availableBytes: Double { Double(min(availableKB, totalKB)) * 1024 }
    /// `free`'s buff/cache column: buffers + page cache + reclaimable slab. Shmem lives in the page
    /// cache but cannot be dropped, so it is left out, as procps does for "cached". nil on old frames.
    public var cacheBytes: Double? {
        guard let cachedKB else { return nil }
        let cached = (cachedKB + (sReclaimableKB ?? 0)).saturatingSub(shmemKB ?? 0)
        return Double(cached + (buffersKB ?? 0)) * 1024
    }
    public var swapTotalBytes: Double { Double(swapTotalKB) * 1024 }
    public var swapUsedBytes: Double { Double(swapTotalKB.saturatingSub(swapFreeKB)) * 1024 }
}

private extension UInt64 {
    func saturatingSub(_ other: UInt64) -> UInt64 { self > other ? self - other : 0 }
}

public struct LoadAvg: Hashable, Sendable {
    public var one, five, fifteen: Double
    public init(one: Double, five: Double, fifteen: Double) { self.one = one; self.five = five; self.fifteen = fifteen }
}

public struct NetCounters: Hashable, Sendable {
    public var interface: String
    public var rxBytes, txBytes: UInt64
    public init(interface: String, rxBytes: UInt64, txBytes: UInt64) { self.interface = interface; self.rxBytes = rxBytes; self.txBytes = txBytes }
}

/// From /proc/diskstats: sectors are always 512 bytes there, regardless of the device.
public struct DiskIOCounters: Hashable, Sendable {
    public var device: String
    public var sectorsRead, sectorsWritten: UInt64
    public init(device: String, sectorsRead: UInt64, sectorsWritten: UInt64) { self.device = device; self.sectorsRead = sectorsRead; self.sectorsWritten = sectorsWritten }
}

public struct Filesystem: Hashable, Sendable {
    public var device: String
    public var mount: String
    public var sizeKB, usedKB, availableKB: UInt64
    public init(device: String, mount: String, sizeKB: UInt64, usedKB: UInt64, availableKB: UInt64) {
        self.device = device; self.mount = mount; self.sizeKB = sizeKB; self.usedKB = usedKB; self.availableKB = availableKB
    }
    /// Same definition as df's Use%: used / (used + available).
    public var usedFraction: Double { let d = Double(usedKB + availableKB); return d > 0 ? Double(usedKB) / d : 0 }
}

/// nvidia-smi fields are nil when the driver reports "[N/A]" (old cards do).
public struct GPUStat: Hashable, Sendable {
    public var index: Int
    public var name: String
    public var utilization: Double?   // percent
    public var memoryUsedMB: Double?
    public var memoryTotalMB: Double?
    public var temperatureC: Double?
    public var powerW: Double?
    public var powerLimitW: Double?
    public var fanPercent: Double?
    /// Links compute processes to their card; nil from collectors before 0.4.
    public var uuid: String?
    public init(index: Int, name: String, utilization: Double?, memoryUsedMB: Double?, memoryTotalMB: Double?, temperatureC: Double?, powerW: Double?,
                powerLimitW: Double? = nil, fanPercent: Double? = nil, uuid: String? = nil) {
        self.index = index; self.name = name; self.utilization = utilization; self.memoryUsedMB = memoryUsedMB
        self.memoryTotalMB = memoryTotalMB; self.temperatureC = temperatureC; self.powerW = powerW
        self.powerLimitW = powerLimitW; self.fanPercent = fanPercent; self.uuid = uuid
    }

    /// "GTX 1660 Ti" from "NVIDIA GeForce GTX 1660 Ti": the vendor prefix is the same on every card.
    public var shortName: String {
        var n = name
        for prefix in ["NVIDIA GeForce ", "NVIDIA ", "GeForce "] where n.hasPrefix(prefix) {
            n = String(n.dropFirst(prefix.count))
            break
        }
        return n.isEmpty ? name : n
    }

    public var memoryFraction: Double? {
        guard let used = memoryUsedMB, let total = memoryTotalMB, total > 0 else { return nil }
        return used / total
    }
}

/// One process holding GPU memory, from `nvidia-smi --query-compute-apps`.
public struct GPUProcess: Hashable, Sendable {
    public var gpuUUID: String
    public var pid: Int
    public var name: String
    public var usedMemoryMB: Double?
    public init(gpuUUID: String, pid: Int, name: String, usedMemoryMB: Double?) {
        self.gpuUUID = gpuUUID; self.pid = pid; self.name = name; self.usedMemoryMB = usedMemoryMB
    }
}

/// One of the largest commands by resident memory, from `ps -eo rss,pid,comm` grouped by name.
/// `count` processes share the name; `pid` is the largest one's; `rssKB` is their sum.
public struct TopProcess: Hashable, Sendable {
    public var pid: Int
    public var name: String
    public var rssKB: UInt64
    public var count: Int
    public init(pid: Int, name: String, rssKB: UInt64, count: Int = 1) {
        self.pid = pid; self.name = name; self.rssKB = rssKB; self.count = count
    }
    public var rssBytes: Double { Double(rssKB) * 1024 }
}

/// A GitHub Actions self-hosted runner. A runner with a Runner.Worker process is running a job.
public struct RunnerStatus: Hashable, Sendable {
    public var name: String        // runner directory name, e.g. "redpen--6"
    public var busy: Bool
    public var uptime: TimeInterval
    public init(name: String, busy: Bool, uptime: TimeInterval) { self.name = name; self.busy = busy; self.uptime = uptime }
}

public struct Container: Hashable, Sendable {
    public var id: String
    public var name: String
    public var state: String       // running, exited, restarting, ...
    public var status: String      // "Up 2 minutes (healthy)"
    public var cpuPercent: Double?
    public var memUsedBytes: Double?
    public var memPercent: Double?
    public init(id: String, name: String, state: String, status: String, cpuPercent: Double? = nil, memUsedBytes: Double? = nil, memPercent: Double? = nil) {
        self.id = id; self.name = name; self.state = state; self.status = status
        self.cpuPercent = cpuPercent; self.memUsedBytes = memUsedBytes; self.memPercent = memPercent
    }
    public var isUnhealthy: Bool { state == "restarting" || status.contains("(unhealthy)") }
}

public struct FailedUnit: Hashable, Sendable {
    public var unit: String
    public var description: String
    public init(unit: String, description: String) { self.unit = unit; self.description = description }
}

/// One collector frame. `containers`/`failedUnits` are nil on fast ticks (section absent),
/// and an empty array when the section was present but had no rows.
public struct Snapshot: Sendable {
    public var timestamp: Date
    public var host: HostInfo?
    public var cpu: CPUCounters?
    public var mem: MemInfo?
    public var load: LoadAvg?
    public var net: [NetCounters]
    public var diskIO: [DiskIOCounters]
    public var filesystems: [Filesystem]
    public var gpus: [GPUStat]
    public var runners: [RunnerStatus]
    public var containers: [Container]?
    public var failedUnits: [FailedUnit]?
    /// Runner identities and jobs; nil on fast ticks and on hosts without runners.
    public var ci: CIStatus?
    /// Only from the host a ci-dispatcher runs on.
    public var dispatch: CIDispatch?
    /// Slow-tick process lists; nil when the section is absent (fast ticks, hosts without nvidia-smi).
    public var gpuProcesses: [GPUProcess]?
    public var topMemory: [TopProcess]?
    public init(timestamp: Date, host: HostInfo? = nil, cpu: CPUCounters? = nil, mem: MemInfo? = nil, load: LoadAvg? = nil,
                net: [NetCounters] = [], diskIO: [DiskIOCounters] = [], filesystems: [Filesystem] = [], gpus: [GPUStat] = [],
                runners: [RunnerStatus] = [], containers: [Container]? = nil, failedUnits: [FailedUnit]? = nil,
                ci: CIStatus? = nil, gpuProcesses: [GPUProcess]? = nil, topMemory: [TopProcess]? = nil) {
        self.timestamp = timestamp; self.host = host; self.cpu = cpu; self.mem = mem; self.load = load; self.net = net
        self.diskIO = diskIO; self.filesystems = filesystems; self.gpus = gpus; self.runners = runners
        self.containers = containers; self.failedUnits = failedUnits; self.ci = ci
        self.gpuProcesses = gpuProcesses; self.topMemory = topMemory
    }
}

// MARK: - Derived metrics (what charts, store and alerts use)

/// Stable metric keys. Stored in SQLite as strings, so never rename a case.
public enum MetricKey: String, CaseIterable, Codable, Sendable {
    case cpuPercent, memPercent, swapPercent, load1, load5, load15, loadPerCore
    case netRxBps, netTxBps, diskReadBps, diskWriteBps, diskUsedMaxPercent
    case gpuPercent, gpuMemPercent, gpuTempC, runnersBusy
    /// Absolute sizes for the GB charts. Used memory needs no key: it is memPercent of the total.
    /// GPU memory is summed over all cards, which gpuMemPercent (the fullest card) cannot give.
    case memCacheBytes, gpuMemUsedMB

    /// Keys offered for alert rules. Byte counts depend on the machine, so percentages cover them.
    public static let alertable: [MetricKey] = allCases.filter { ![.memCacheBytes, .gpuMemUsedMB].contains($0) }
}

public struct MetricSample: Hashable, Sendable {
    public var timestamp: Date
    public var values: [MetricKey: Double]
    public init(timestamp: Date, values: [MetricKey: Double]) { self.timestamp = timestamp; self.values = values }
}

public enum HostState: String, Sendable, Codable {
    case connecting, up, unreachable, paused
}
