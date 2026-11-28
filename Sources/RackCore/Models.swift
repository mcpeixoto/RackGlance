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
    public init(totalKB: UInt64, availableKB: UInt64, swapTotalKB: UInt64, swapFreeKB: UInt64) {
        self.totalKB = totalKB; self.availableKB = availableKB; self.swapTotalKB = swapTotalKB; self.swapFreeKB = swapFreeKB
    }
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
    public init(index: Int, name: String, utilization: Double?, memoryUsedMB: Double?, memoryTotalMB: Double?, temperatureC: Double?, powerW: Double?) {
        self.index = index; self.name = name; self.utilization = utilization; self.memoryUsedMB = memoryUsedMB
        self.memoryTotalMB = memoryTotalMB; self.temperatureC = temperatureC; self.powerW = powerW
    }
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
    public init(timestamp: Date, host: HostInfo? = nil, cpu: CPUCounters? = nil, mem: MemInfo? = nil, load: LoadAvg? = nil,
                net: [NetCounters] = [], diskIO: [DiskIOCounters] = [], filesystems: [Filesystem] = [], gpus: [GPUStat] = [],
                runners: [RunnerStatus] = [], containers: [Container]? = nil, failedUnits: [FailedUnit]? = nil,
                ci: CIStatus? = nil) {
        self.timestamp = timestamp; self.host = host; self.cpu = cpu; self.mem = mem; self.load = load; self.net = net
        self.diskIO = diskIO; self.filesystems = filesystems; self.gpus = gpus; self.runners = runners
        self.containers = containers; self.failedUnits = failedUnits; self.ci = ci
    }
}

// MARK: - Derived metrics (what charts, store and alerts use)

/// Stable metric keys. Stored in SQLite as strings, so never rename a case.
public enum MetricKey: String, CaseIterable, Codable, Sendable {
    case cpuPercent, memPercent, swapPercent, load1, load5, load15, loadPerCore
    case netRxBps, netTxBps, diskReadBps, diskWriteBps, diskUsedMaxPercent
    case gpuPercent, gpuMemPercent, gpuTempC, runnersBusy
}

public struct MetricSample: Hashable, Sendable {
    public var timestamp: Date
    public var values: [MetricKey: Double]
    public init(timestamp: Date, values: [MetricKey: Double]) { self.timestamp = timestamp; self.values = values }
}

public enum HostState: String, Sendable, Codable {
    case connecting, up, unreachable, paused
}
