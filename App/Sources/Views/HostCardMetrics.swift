import SwiftUI
import RackCore

struct HostCardMetrics: View {
    let monitor: HostMonitor

    private var values: [MetricKey: Double] { monitor.latest?.values ?? [:] }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            MetricBar(title: "CPU", percent: values[.cpuPercent])
            MetricBar(title: "Memory", percent: values[.memPercent])
            MetricBar(title: "Disk", percent: values[.diskUsedMaxPercent])
            loadRow
            ratesRow
            CPUSparkline(samples: monitor.recent)
            badges
        }
    }

    private var loadRow: some View {
        HStack(spacing: 4) {
            Text("Load").foregroundStyle(.secondary)
            Text([values[.load1], values[.load5], values[.load15]]
                .map { $0.map(Formatting.load) ?? Formatting.placeholder }
                .joined(separator: "  "))
                .monospacedDigit()
            Spacer()
            if let cores = monitor.info?.cores, cores > 0 {
                Text("\(cores) cores").foregroundStyle(.secondary)
            }
        }
        .font(.callout)
    }

    private var ratesRow: some View {
        HStack(spacing: 10) {
            rate("arrow.down", values[.netRxBps], help: "Network in")
            rate("arrow.up", values[.netTxBps], help: "Network out")
            Spacer()
            rate("internaldrive", values[.diskReadBps], help: "Disk read", suffix: "r")
            rate("internaldrive", values[.diskWriteBps], help: "Disk write", suffix: "w")
        }
        .font(.caption)
        .monospacedDigit()
    }

    private func rate(_ symbol: String, _ value: Double?, help: String, suffix: String = "") -> some View {
        HStack(spacing: 2) {
            Image(systemName: symbol).foregroundStyle(.secondary)
            Text(value.map(Formatting.bytesPerSecond) ?? Formatting.placeholder)
            if !suffix.isEmpty { Text(suffix).foregroundStyle(.secondary) }
        }
        .help(help)
    }

    @ViewBuilder
    private var badges: some View {
        let running = monitor.containers.filter { $0.state == "running" }.count
        let busy = monitor.runners.filter(\.busy).count
        let hasGPU = !monitor.gpus.isEmpty
        if hasGPU || !monitor.containers.isEmpty || !monitor.failedUnits.isEmpty || !monitor.runners.isEmpty {
            HStack(spacing: 4) {
                if hasGPU {
                    Badge(systemImage: "cpu", text: gpuText).help("GPU")
                }
                if !monitor.containers.isEmpty {
                    Badge(systemImage: "shippingbox", text: "\(running)/\(monitor.containers.count)")
                        .help("Containers running")
                }
                if !monitor.failedUnits.isEmpty {
                    Badge(systemImage: "exclamationmark.triangle", text: "\(monitor.failedUnits.count) failed", tint: .red)
                        .help("Failed systemd units")
                }
                if !monitor.runners.isEmpty {
                    Badge(systemImage: "gearshape.2", text: "\(busy)/\(monitor.runners.count)")
                        .help("Runners busy")
                }
            }
        }
    }

    private var gpuText: String {
        var parts: [String] = []
        if let util = values[.gpuPercent] { parts.append(Formatting.percent(util)) }
        if let temp = values[.gpuTempC] { parts.append(Formatting.temperature(temp)) }
        return parts.isEmpty ? Formatting.placeholder : parts.joined(separator: " ")
    }
}
