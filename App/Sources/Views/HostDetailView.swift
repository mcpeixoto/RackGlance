import SwiftUI
import RackCore

enum DetailTab: String, CaseIterable, Identifiable {
    case overview, processes, containers, services, runners, disks
    var id: String { rawValue }
    var title: String { rawValue.capitalized }

    /// Case-insensitive match on the tab title, for the debug hook.
    init?(name: String) {
        guard let tab = Self.allCases.first(where: { $0.rawValue == name.lowercased() }) else { return nil }
        self = tab
    }
}

struct HostDetailView: View {
    let hostID: UUID?
    /// Tab to show first; the debug window uses it, normal windows restore their own.
    var initialTab: DetailTab?
    var initialRange: HistoryRange?
    @Environment(AppModel.self) private var model
    @SceneStorage("detail.tab") private var storedTab: DetailTab = .overview
    @SceneStorage("detail.range") private var storedRange: HistoryRange = .hour
    // Mirrors of the scene storage. Outside a SwiftUI scene (the debug window is a plain
    // NSWindow) scene storage ignores writes, so the controls would not respond.
    @State private var tabOverride: DetailTab?
    @State private var rangeOverride: HistoryRange?

    private var tab: Binding<DetailTab> {
        Binding(get: { tabOverride ?? storedTab }, set: { tabOverride = $0; storedTab = $0 })
    }

    private var range: Binding<HistoryRange> {
        Binding(get: { rangeOverride ?? storedRange }, set: { rangeOverride = $0; storedRange = $0 })
    }

    var body: some View {
        if let hostID, let host = model.hosts.first(where: { $0.id == hostID }) {
            let monitor = model.monitor(for: hostID)
            let ci = model.ciStatus(for: host)
            VStack(spacing: 0) {
                HostDetailHeader(host: host, monitor: monitor, tab: tab, range: range)
                Divider()
                TabView(selection: tab) {
                    OverviewTab(hostID: hostID, range: range.wrappedValue, interval: host.interval, cores: monitor?.info?.cores,
                                memTotalBytes: monitor?.mem?.totalBytes,
                                gpuMemTotalsMB: monitor?.gpus.compactMap(\.memoryTotalMB) ?? [])
                        .tabItem { Text(DetailTab.overview.title) }
                        .tag(DetailTab.overview)
                    ProcessesTab(topMemory: monitor?.topMemory ?? [], gpuProcesses: monitor?.gpuProcesses ?? [],
                                 gpus: monitor?.gpus ?? [], mem: monitor?.mem, receivedAt: monitor?.processesReceivedAt)
                        .tabItem { Text(DetailTab.processes.title) }
                        .tag(DetailTab.processes)
                    ContainersTab(containers: monitor?.containers ?? [])
                        .tabItem { Text(DetailTab.containers.title) }
                        .tag(DetailTab.containers)
                    ServicesTab(failedUnits: monitor?.failedUnits ?? [])
                        .tabItem { Text(DetailTab.services.title) }
                        .tag(DetailTab.services)
                    RunnersTab(runners: monitor?.runners ?? [], ci: ci?.status, ciReceivedAt: ci?.receivedAt)
                        .tabItem { Text(DetailTab.runners.title) }
                        .tag(DetailTab.runners)
                    DisksTab(filesystems: monitor?.filesystems ?? [])
                        .tabItem { Text(DetailTab.disks.title) }
                        .tag(DetailTab.disks)
                }
                .padding([.horizontal, .bottom])
                .padding(.top, 10)
            }
            .frame(minWidth: 680, minHeight: 520)
            .navigationTitle(host.name)
            .navigationSubtitle(monitor?.state.label ?? "Disabled")
            .onAppear {
                if let initialTab { tabOverride = initialTab }
                if let initialRange { rangeOverride = initialRange }
            }
        } else {
            ContentUnavailableView("Host not found", systemImage: "server.rack",
                                   description: Text("It may have been removed in Settings."))
                .frame(minWidth: 320, minHeight: 200)
        }
    }
}

/// Name, connection and machine facts, the current readings, and the history range.
private struct HostDetailHeader: View {
    let host: HostConfig
    let monitor: HostMonitor?
    @Binding var tab: DetailTab
    @Binding var range: HistoryRange

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 8) {
                StateDot(state: monitor?.state)
                Text(host.name).font(.title2.weight(.semibold))
                Text(host.sshTarget).foregroundStyle(.secondary).textSelection(.enabled)
                Spacer()
                // Only the Overview charts use the range; elsewhere it would be a dead control.
                Picker("Range", selection: $range) {
                    ForEach(HistoryRange.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .opacity(tab == .overview ? 1 : 0)
                .disabled(tab != .overview)
            }
            HStack(spacing: 16) {
                facts
                Spacer(minLength: 12)
                readings
            }
            .font(.callout)
            if let status {
                Text(status).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 12)
    }

    private var facts: some View {
        HStack(spacing: 14) {
            if let info = monitor?.info {
                Fact(symbol: "clock", text: "up \(Formatting.uptime(info.uptime))")
                Fact(symbol: "cpu", text: "\(info.cores) cores")
                Fact(symbol: "terminal", text: "\(info.kernel) · \(info.arch)")
            } else {
                Fact(symbol: "questionmark.circle", text: "No host details yet")
            }
        }
        .foregroundStyle(.secondary)
        .lineLimit(1)
    }

    private var readings: some View {
        let values = monitor?.state == .up ? monitor?.latest?.values ?? [:] : [:]
        return HStack(spacing: 14) {
            Reading(title: "CPU", value: values[.cpuPercent].map(Formatting.percent))
            Reading(title: "Mem", value: memory(values))
                .help(values[.memPercent].map { "\(Formatting.percent($0)) of memory in use" } ?? "")
            if let gpus = monitor?.gpus, monitor?.state == .up {
                ForEach(gpus, id: \.index) { gpu in
                    if let used = gpu.memoryUsedMB, let total = gpu.memoryTotalMB {
                        Reading(title: gpus.count > 1 ? "VRAM \(gpu.index)" : "VRAM",
                                value: Formatting.memoryPair(used: used * 1_048_576, total: total * 1_048_576))
                            .help(gpu.name)
                    }
                }
            }
            Reading(title: "Load", value: values[.load1].map(Formatting.load))
        }
    }

    private func memory(_ values: [MetricKey: Double]) -> String? {
        guard let mem = monitor?.mem, mem.totalKB > 0, !values.isEmpty else {
            return values[.memPercent].map(Formatting.percent)
        }
        return Formatting.memoryPair(used: mem.usedBytes, total: mem.totalBytes)
    }

    /// Why there are no live readings.
    private var status: String? {
        guard let monitor else { return "Monitoring is off for this host." }
        switch monitor.state {
        case .up: return nil
        case .paused: return "Paused."
        case .connecting, .unreachable:
            var parts: [String] = []
            if let seen = monitor.lastSeen { parts.append("Last seen \(Formatting.relative(seen)).") }
            if let error = monitor.lastError, !error.isEmpty { parts.append(error) }
            return parts.isEmpty ? nil : parts.joined(separator: " ")
        }
    }
}

private struct Fact: View {
    let symbol: String
    let text: String
    var body: some View {
        Label(text, systemImage: symbol).labelStyle(.titleAndIcon)
    }
}

private struct Reading: View {
    let title: String
    let value: String?
    var body: some View {
        HStack(spacing: 4) {
            Text(title).foregroundStyle(.secondary)
            Text(value ?? Formatting.placeholder).monospacedDigit().fontWeight(.medium)
        }
    }
}
