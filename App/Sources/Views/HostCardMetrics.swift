import SwiftUI
import RackCore

struct HostCardMetrics: View {
    let monitor: HostMonitor

    private var values: [MetricKey: Double] { monitor.latest?.values ?? [:] }
    private var cores: Int { monitor.info?.cores ?? 0 }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            MetricBar(title: "CPU", percent: values[.cpuPercent])
            MetricBar(title: "Memory", percent: values[.memPercent])
            MetricBar(title: "Disk", percent: values[.diskUsedMaxPercent])
            CPUSparkline(samples: monitor.recent)
                .padding(.vertical, 1)
            loadRow
            ioRow
            badges
        }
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
        let hasGPU = !monitor.gpus.isEmpty
        if hasGPU || !monitor.containers.isEmpty || !monitor.failedUnits.isEmpty || !monitor.runners.isEmpty {
            FlowLayout(spacing: 4, rowSpacing: 4) {
                if hasGPU {
                    Badge(systemImage: "cpu", text: gpuText, help: gpuHelp)
                }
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

    private var gpuText: String {
        var parts: [String] = []
        if let util = values[.gpuPercent] { parts.append(Formatting.percent(util)) }
        if let temp = values[.gpuTempC] { parts.append(Formatting.temperature(temp)) }
        return "GPU " + (parts.isEmpty ? Formatting.placeholder : parts.joined(separator: " · "))
    }

    private var gpuHelp: String {
        let names = monitor.gpus.map(\.name).joined(separator: ", ")
        var parts = ["GPU \(names)"]
        if let util = values[.gpuPercent] { parts.append("utilisation \(Formatting.percent(util))") }
        if let temp = values[.gpuTempC] { parts.append("temperature \(Formatting.temperature(temp))") }
        return parts.joined(separator: ", ")
    }
}
