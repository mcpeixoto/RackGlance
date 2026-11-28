import SwiftUI
import RackCore

struct HostCardMetrics: View {
    let monitor: HostMonitor

    private var values: [MetricKey: Double] { monitor.latest?.values ?? [:] }
    private var cores: Int { monitor.info?.cores ?? 0 }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            MetricBar(title: "CPU", percent: values[.cpuPercent])
            memoryRow
            MetricBar(title: "Disk", percent: values[.diskUsedMaxPercent])
            ForEach(monitor.gpus, id: \.index) { GPURow(gpu: $0) }
            CPUSparkline(samples: monitor.recent)
                .padding(.vertical, 1)
            loadRow
            ioRow
            badges
        }
    }

    // MARK: - Memory

    @ViewBuilder
    private var memoryRow: some View {
        if let mem = monitor.mem, mem.totalKB > 0 {
            MetricBar(title: "Memory", percent: values[.memPercent],
                      value: Formatting.memoryPair(used: mem.usedBytes, total: mem.totalBytes),
                      help: memoryHelp(mem))
            // Swap in use is worth a line; an idle swap file is not.
            if let swap = values[.swapPercent], swap >= 1, mem.swapTotalKB > 0 {
                HStack(spacing: 4) {
                    Text("Swap").foregroundStyle(.secondary)
                    Text(Formatting.memoryPair(used: mem.swapUsedBytes, total: mem.swapTotalBytes))
                        .monospacedDigit()
                        .foregroundStyle(UsageLevel(percent: swap) == .normal ? Color.secondary : UsageLevel(percent: swap).color)
                    Spacer()
                }
                .font(.caption)
                .padding(.leading, 60)
                .padding(.top, -3)
                .help("Swap in use: \(Formatting.percent(swap)) of \(Formatting.memory(mem.swapTotalBytes))")
                .accessibilityElement(children: .combine)
            }
        } else {
            MetricBar(title: "Memory", percent: values[.memPercent])
        }
    }

    private func memoryHelp(_ mem: MemInfo) -> String {
        var lines = ["Used \(Formatting.memory(mem.usedBytes)) of \(Formatting.memory(mem.totalBytes))"
            + (values[.memPercent].map { " (\(Formatting.percent($0)))" } ?? "")]
        if let cache = mem.cacheBytes { lines.append("Cache \(Formatting.memory(cache)), freed on demand") }
        lines.append("Available \(Formatting.memory(mem.availableBytes))")
        return lines.joined(separator: "\n")
    }

    // MARK: - Load

    private var loadRow: some View {
        let load1 = values[.load1]
        let level = load1.map { UsageLevel(load: $0, cores: cores) } ?? .normal
        return HStack(spacing: 6) {
            Text("Load").foregroundStyle(.secondary)
            HStack(spacing: 5) {
                Text(load1.map(Formatting.loadShort) ?? Formatting.placeholder)
                    .foregroundStyle(level == .normal ? Color.primary : level.color)
                    .fontWeight(level == .normal ? .regular : .semibold)
                Text(values[.load5].map(Formatting.loadShort) ?? Formatting.placeholder)
                Text(values[.load15].map(Formatting.loadShort) ?? Formatting.placeholder)
            }
            .monospacedDigit()
            .help("Load average over 1, 5 and 15 minutes")
            Spacer()
            if let load1, let perCore = Formatting.loadPerCore(load1, cores: cores) {
                Text(perCore)
                    .monospacedDigit()
                    .foregroundStyle(level == .normal ? Color.secondary : level.color)
                    .help("1-minute load divided by \(cores) cores; above 1× means tasks are waiting for a CPU")
            } else if cores > 0 {
                Text(Formatting.count(cores, "core")).foregroundStyle(.secondary)
            }
        }
        .font(.callout)
        .accessibilityElement(children: .combine)
    }

    // MARK: - Network and disk I/O

    private var ioRow: some View {
        HStack(spacing: 0) {
            rate("arrow.down.circle", values[.netRxBps], help: "Network received", label: "Network in")
            rate("arrow.up.circle", values[.netTxBps], help: "Network sent", label: "Network out")
            Spacer(minLength: 6)
            rate("arrow.down.doc", values[.diskReadBps], help: "Disk read", label: "Disk read", prefix: "R")
            rate("arrow.up.doc", values[.diskWriteBps], help: "Disk written", label: "Disk write", prefix: "W")
        }
        .font(.caption)
    }

    private func rate(_ symbol: String, _ value: Double?, help: String, label: String, prefix: String? = nil) -> some View {
        let text = value.map(Formatting.bytesPerSecond) ?? Formatting.placeholder
        return HStack(spacing: 2) {
            Image(systemName: symbol).foregroundStyle(.secondary).imageScale(.small)
            if let prefix { Text(prefix).foregroundStyle(.secondary) }
            Text(text)
                .monospacedDigit()
                .lineLimit(1)
                .frame(minWidth: 58, alignment: .leading)
        }
        .help(help)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(text)
    }

    // MARK: - Chips

    @ViewBuilder
    private var badges: some View {
        let running = monitor.containers.filter { $0.state == "running" }.count
        let unhealthy = monitor.containers.filter(\.isUnhealthy).count
        let busy = monitor.runners.filter(\.busy).count
        if !monitor.containers.isEmpty || !monitor.failedUnits.isEmpty || !monitor.runners.isEmpty {
            FlowLayout(spacing: 4, rowSpacing: 4) {
                if !monitor.containers.isEmpty {
                    let allUp = running == monitor.containers.count && unhealthy == 0
                    Badge(systemImage: "shippingbox",
                          text: "\(running)/\(monitor.containers.count) containers",
                          tint: allUp ? .secondary : .orange,
                          help: "\(running) of \(monitor.containers.count) Docker containers running"
                              + (unhealthy > 0 ? ", \(unhealthy) unhealthy" : ""))
                }
                if !monitor.failedUnits.isEmpty {
                    Badge(systemImage: "exclamationmark.triangle",
                          text: Formatting.count(monitor.failedUnits.count, "failed unit"),
                          tint: .red,
                          help: "Failed systemd units: " + monitor.failedUnits.map(\.unit).joined(separator: ", "))
                }
                if !monitor.runners.isEmpty {
                    Badge(systemImage: "gearshape.2",
                          text: "\(busy) busy / \(monitor.runners.count) runners",
                          tint: busy > 0 ? .orange : .secondary,
                          help: runnersHelp(busy: busy))
                }
            }
        }
    }

    /// Names what the busy runners are doing, once the slow tick has said.
    private func runnersHelp(busy: Int) -> String {
        var text = "\(busy) of \(monitor.runners.count) GitHub Actions runners are running a job"
        let jobs = monitor.ci?.running ?? []
        guard !jobs.isEmpty else { return text }
        let extra = Date().timeIntervalSince(monitor.ciReceivedAt ?? Date())
        for job in jobs.sorted(by: { $0.elapsed > $1.elapsed }).prefix(12) {
            text += "\n• " + CIJobLine.title(repo: job.repo, workflow: job.workflow, job: job.job)
                + " (\(job.runner), \(Formatting.uptime(job.elapsed + max(0, extra))))"
        }
        if jobs.count > 12 { text += "\n… and \(jobs.count - 12) more" }
        return text
    }
}

/// One GPU: its name with utilisation, temperature and power, then a VRAM bar. Old cards
/// report some of these as N/A; those simply drop out.
private struct GPURow: View {
    let gpu: GPUStat

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(gpu.shortName).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 4)
                Text(stats.isEmpty ? Formatting.placeholder : stats.joined(separator: " · "))
                    .monospacedDigit()
                    .lineLimit(1)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            MetricBar(title: "VRAM", percent: gpu.memoryFraction.map { $0 * 100 },
                      value: vram, help: help)
        }
        .padding(.top, 2)
        .help(help)
        .accessibilityElement(children: .combine)
    }

    private var stats: [String] {
        var parts: [String] = []
        if let u = gpu.utilization { parts.append(Formatting.percent(u)) }
        if let t = gpu.temperatureC { parts.append(Formatting.temperature(t)) }
        if let p = gpu.powerW { parts.append(Formatting.watts(p)) }
        return parts
    }

    private var vram: String? {
        guard let used = gpu.memoryUsedMB, let total = gpu.memoryTotalMB else { return nil }
        return Formatting.memoryPair(used: used * 1024 * 1024, total: total * 1024 * 1024)
    }

    private var help: String {
        var lines = ["GPU \(gpu.index): \(gpu.name)"]
        if let vram { lines.append("Memory \(vram)") }
        if let u = gpu.utilization { lines.append("Utilisation \(Formatting.percent(u))") }
        if let t = gpu.temperatureC { lines.append("Temperature \(Formatting.temperature(t))") }
        if let p = gpu.powerW {
            lines.append("Power \(Formatting.watts(p))" + (gpu.powerLimitW.map { " of \(Formatting.watts($0)) limit" } ?? ""))
        }
        if let f = gpu.fanPercent { lines.append("Fan \(Formatting.percent(f))") }
        return lines.joined(separator: "\n")
    }
}
