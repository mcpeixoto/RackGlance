import Foundation

/// Converts raw counters into the values charts, the store and alerts work with.
public enum MetricsDeriver {
    /// Rate metrics (cpu%, net, disk io) need `previous`; without it, or if a counter went backwards
    /// (reboot / wrap), those keys are omitted. dt = timestamp difference; if dt <= 0 omit rates.
    public static func derive(previous: Snapshot?, current: Snapshot) -> MetricSample {
        var v: [MetricKey: Double] = [:]

        if let mem = current.mem, mem.totalKB > 0 {
            v[.memPercent] = clampPercent(100 * (1 - Double(mem.availableKB) / Double(mem.totalKB)))
            v[.swapPercent] = mem.swapTotalKB > 0
                ? clampPercent(100 * (1 - Double(mem.swapFreeKB) / Double(mem.swapTotalKB)))
                : 0
            if let cache = mem.cacheBytes { v[.memCacheBytes] = cache }
        }
        if let load = current.load {
            v[.load1] = load.one; v[.load5] = load.five; v[.load15] = load.fifteen
            if let cores = current.host?.cores, cores > 0 { v[.loadPerCore] = load.one / Double(cores) }
        }
        if let maxUsed = current.filesystems.map(\.usedFraction).max() { v[.diskUsedMaxPercent] = maxUsed * 100 }
        if let util = current.gpus.compactMap(\.utilization).max() { v[.gpuPercent] = util }
        let gpuMem = current.gpus.compactMap { g -> Double? in
            guard let used = g.memoryUsedMB, let total = g.memoryTotalMB, total > 0 else { return nil }
            return 100 * used / total
        }
        if let m = gpuMem.max() { v[.gpuMemPercent] = m }
        let gpuUsed = current.gpus.compactMap(\.memoryUsedMB)
        if !gpuUsed.isEmpty { v[.gpuMemUsedMB] = gpuUsed.reduce(0, +) }
        if let t = current.gpus.compactMap(\.temperatureC).max() { v[.gpuTempC] = t }
        // A host without runners has nothing to chart; a constant 0 would only be noise.
        if !current.runners.isEmpty { v[.runnersBusy] = Double(current.runners.filter(\.busy).count) }

        if let previous {
            let dt = current.timestamp.timeIntervalSince(previous.timestamp)
            if dt > 0 { addRates(into: &v, previous: previous, current: current, dt: dt) }
        }
        return MetricSample(timestamp: current.timestamp, values: v)
    }

    /// Interfaces counted in net totals: excludes lo, docker*, br-*, veth*, virbr*, tun*, tap*, wg* is INCLUDED (real traffic), cni*, flannel*, cali*, vxlan*.
    public static func isPhysicalInterface(_ name: String) -> Bool {
        // Virtual bridges and container veths mirror traffic already counted on the uplink.
        guard !name.isEmpty, name != "lo" else { return false }
        let virtualPrefixes = ["docker", "br-", "veth", "virbr", "tun", "tap", "cni", "flannel", "cali", "vxlan"]
        return !virtualPrefixes.contains { name.hasPrefix($0) }
    }

    private static func addRates(into v: inout [MetricKey: Double], previous: Snapshot, current: Snapshot, dt: Double) {
        if let p = previous.cpu, let c = current.cpu,
           c.total >= p.total, c.idleAll >= p.idleAll {
            let dTotal = Double(c.total - p.total)
            let dIdle = Double(c.idleAll - p.idleAll)
            if dTotal > 0 { v[.cpuPercent] = clampPercent(100 * (1 - dIdle / dTotal)) }
        }

        let prevNet = Dictionary(previous.net.map { ($0.interface, $0) }, uniquingKeysWith: { a, _ in a })
        var rx = 0.0, tx = 0.0, matched = false, netBackwards = false
        for n in current.net where isPhysicalInterface(n.interface) {
            guard let p = prevNet[n.interface] else { continue }
            guard n.rxBytes >= p.rxBytes, n.txBytes >= p.txBytes else { netBackwards = true; break }
            matched = true
            rx += Double(n.rxBytes - p.rxBytes)
            tx += Double(n.txBytes - p.txBytes)
        }
        if matched && !netBackwards {
            v[.netRxBps] = rx / dt
            v[.netTxBps] = tx / dt
        }

        let prevDisk = Dictionary(previous.diskIO.map { ($0.device, $0) }, uniquingKeysWith: { a, _ in a })
        var read = 0.0, written = 0.0, diskMatched = false, diskBackwards = false
        for d in current.diskIO {
            guard let p = prevDisk[d.device] else { continue }
            guard d.sectorsRead >= p.sectorsRead, d.sectorsWritten >= p.sectorsWritten else { diskBackwards = true; break }
            diskMatched = true
            read += Double(d.sectorsRead - p.sectorsRead)
            written += Double(d.sectorsWritten - p.sectorsWritten)
        }
        if diskMatched && !diskBackwards {
            v[.diskReadBps] = read * 512 / dt
            v[.diskWriteBps] = written * 512 / dt
        }
    }

    private static func clampPercent(_ x: Double) -> Double { min(100, max(0, x)) }
}
