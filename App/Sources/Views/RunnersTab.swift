import AppKit
import SwiftUI
import RackCore

private struct RunnerRow: Identifiable {
    let name: String
    let busy: Bool
    let uptime: TimeInterval
    /// GitHub's name for the runner and the repository it serves, once a slow tick reported them.
    let agent: String
    let repo: String
    var id: String { name }
    /// Sort key: busy runners first when ascending.
    var busyRank: Int { busy ? 0 : 1 }

    init(_ r: RunnerStatus, identity: CIRunner?) {
        name = r.name; busy = r.busy; uptime = r.uptime
        agent = identity?.name ?? ""
        repo = identity.map { $0.repo ?? GitHubURL.orgName($0.gitHubURL).map { "\($0) (organisation)" } ?? "" } ?? ""
    }
}

private struct RunningRow: Identifiable {
    let job: CIJob
    let elapsed: TimeInterval
    var id: String { job.id }
    var repo: String { job.repo }
    var workflow: String { job.workflow }
    var name: String { job.job }
    var runner: String { job.runner }
    var trigger: String { [job.event, job.ref].filter { !$0.isEmpty }.joined(separator: " · ") }
}

private struct FinishedRow: Identifiable {
    let job: CIFinishedJob
    var id: String { job.id }
    var repo: String { job.repo }
    var title: String { [job.workflow, job.job].filter { !$0.isEmpty }.joined(separator: " › ") }
    var runner: String { job.runner }
    var duration: TimeInterval { job.duration ?? -1 }
    var finished: Date { job.finished ?? job.started ?? .distantPast }
    var resultRank: Int {
        switch job.result {
        case .failed: 0
        case .cancelled: 1
        case .other: 2
        case .succeeded: 3
        }
    }
}

struct RunnersTab: View {
    let runners: [RunnerStatus]
    var ci: CIStatus?
    var ciReceivedAt: Date?
    @State private var sortOrder = [KeyPathComparator(\RunnerRow.name)]
    @State private var runningOrder = [KeyPathComparator(\RunningRow.elapsed, order: .reverse)]
    @State private var finishedOrder = [KeyPathComparator(\FinishedRow.finished, order: .reverse)]

    var body: some View {
        if runners.isEmpty && (ci?.running.isEmpty ?? true) && (ci?.finished.isEmpty ?? true) {
            ContentUnavailableView("No runners", systemImage: "figure.run",
                                   description: Text("No GitHub Actions runner processes found on this host."))
        } else {
            // Empty sections take one line; only tables get vertical room.
            let hasRunning = !(ci?.running.isEmpty ?? true)
            let hasRecent = !(ci?.finished.isEmpty ?? true)
            VStack(alignment: .leading, spacing: 14) {
                runningSection
                    .frame(minHeight: hasRunning ? 110 : nil, idealHeight: hasRunning ? 150 : nil, alignment: .topLeading)
                    .fixedSize(horizontal: false, vertical: !hasRunning)
                recentSection
                    .frame(minHeight: hasRecent ? 140 : nil, idealHeight: hasRecent ? 240 : nil, alignment: .topLeading)
                    .fixedSize(horizontal: false, vertical: !hasRecent)
                runnersSection
                    .frame(minHeight: 140)
            }
            .padding()
        }
    }

    // MARK: - Running

    private var runningSection: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let extra = max(0, context.date.timeIntervalSince(ciReceivedAt ?? context.date))
            let rows = (ci?.running ?? []).map { RunningRow(job: $0, elapsed: $0.elapsed + extra) }.sorted(using: runningOrder)
            VStack(alignment: .leading, spacing: 6) {
                SectionTitle(title: "Running jobs", detail: ci == nil ? nil : "\(rows.count)")
                if ci == nil {
                    waitingForSlowTick
                } else if rows.isEmpty {
                    EmptyLine(text: "No job is running on this host.")
                } else {
                    Table(rows, sortOrder: $runningOrder) {
                        TableColumn("Repository", value: \.repo) { row in
                            Text(row.repo.isEmpty ? Formatting.placeholder : row.repo).help(row.repo)
                        }
                        TableColumn("Workflow", value: \.workflow) { row in
                            Text(row.workflow).help(row.job.runNumber.isEmpty ? row.workflow : "Run #\(row.job.runNumber)")
                        }
                        TableColumn("Job", value: \.name)
                        TableColumn("Event / ref", value: \.trigger) { row in
                            Text(row.trigger).foregroundStyle(.secondary)
                        }
                        TableColumn("Runner", value: \.runner)
                        TableColumn("Elapsed", value: \.elapsed) { row in
                            Text(Formatting.uptime(row.elapsed))
                                .monospacedDigit()
                                .frame(maxWidth: .infinity, alignment: .trailing)
                        }
                        .width(64)
                        TableColumn("") { row in
                            OpenRunButton(url: row.job.url)
                        }
                        .width(28)
                    }
                }
            }
        }
    }

    // MARK: - Recent

    private var recentSection: some View {
        let rows = (ci?.finished ?? []).map(FinishedRow.init).sorted(using: finishedOrder)
        return VStack(alignment: .leading, spacing: 6) {
            SectionTitle(title: "Recent jobs", detail: ci == nil ? nil : summary(of: rows))
            if ci == nil {
                waitingForSlowTick
            } else if rows.isEmpty {
                EmptyLine(text: "No finished job logs on this host yet.")
            } else {
                TimelineView(.periodic(from: .now, by: 30)) { context in
                    Table(rows, sortOrder: $finishedOrder) {
                        TableColumn("", value: \.resultRank) { row in
                            CIResultIcon(result: row.job.result)
                        }
                        .width(22)
                        TableColumn("Repository", value: \.repo) { row in
                            Text(row.repo.isEmpty ? Formatting.placeholder : row.repo).help(row.repo)
                        }
                        TableColumn("Workflow › job", value: \.title) { row in
                            Text(row.title).help(row.job.runNumber.isEmpty ? row.title : "Run #\(row.job.runNumber)")
                        }
                        TableColumn("Runner", value: \.runner)
                        TableColumn("Duration", value: \.duration) { row in
                            Text(row.duration < 0 ? Formatting.placeholder : Formatting.uptime(row.duration))
                                .monospacedDigit()
                                .frame(maxWidth: .infinity, alignment: .trailing)
                        }
                        .width(70)
                        TableColumn("Finished", value: \.finished) { row in
                            Text(row.job.finished.map { Formatting.relative($0, now: context.date) } ?? Formatting.placeholder)
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .trailing)
                                .help(row.job.finished.map { $0.formatted(date: .abbreviated, time: .standard) } ?? "Unknown")
                        }
                        .width(84)
                        TableColumn("") { row in
                            OpenRunButton(url: row.job.url)
                        }
                        .width(28)
                    }
                }
            }
        }
    }

    private func summary(of rows: [FinishedRow]) -> String {
        let failed = rows.filter { $0.job.result == .failed }.count
        return failed > 0 ? "\(rows.count) · \(failed) failed" : "\(rows.count)"
    }

    // MARK: - Runners

    private var runnersSection: some View {
        let identities = Dictionary((ci?.runners ?? []).map { ($0.directory, $0) }, uniquingKeysWith: { a, _ in a })
        let rows = runners.map { RunnerRow($0, identity: identities[$0.name]) }.sorted(using: sortOrder)
        return VStack(alignment: .leading, spacing: 6) {
            SectionTitle(title: "Runners", detail: "\(runners.filter(\.busy).count) of \(runners.count) busy")
            Table(rows, sortOrder: $sortOrder) {
                TableColumn("Name", value: \.name) { row in
                    Text(row.name).help(row.agent.isEmpty ? row.name : "Registered on GitHub as \(row.agent)")
                }
                TableColumn("Repository", value: \.repo) { row in
                    Text(row.repo.isEmpty ? Formatting.placeholder : row.repo)
                        .foregroundStyle(row.repo.isEmpty ? Color.secondary : Color.primary)
                }
                TableColumn("State", value: \.busyRank) { row in
                    HStack(spacing: 5) {
                        Circle().fill(row.busy ? Color.orange : Color.secondary.opacity(0.5)).frame(width: 7, height: 7)
                        Text(row.busy ? "Busy" : "Idle").foregroundStyle(row.busy ? Color.primary : Color.secondary)
                    }
                    .accessibilityElement(children: .combine)
                }
                .width(70)
                TableColumn("Uptime", value: \.uptime) { row in
                    Text(Formatting.uptime(row.uptime))
                        .monospacedDigit()
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
                .width(80)
            }
        }
    }

    private var waitingForSlowTick: some View {
        EmptyLine(text: "Job details arrive with the next slow sample.")
    }
}

private struct SectionTitle: View {
    let title: String
    let detail: String?
    var body: some View {
        HStack(spacing: 6) {
            Text(title).font(.headline)
            if let detail { Text(detail).font(.callout).foregroundStyle(.secondary).monospacedDigit() }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

private struct EmptyLine: View {
    let text: String
    var body: some View {
        Text(text).font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct CIResultIcon: View {
    let result: CIJobResult
    var body: some View {
        Group {
            switch result {
            case .succeeded: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            case .failed: Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
            case .cancelled: Image(systemName: "slash.circle").foregroundStyle(.secondary)
            case .other: Image(systemName: "questionmark.circle").foregroundStyle(.secondary)
            }
        }
        .help(result.label)
        .accessibilityLabel(result.label)
    }
}

private struct OpenRunButton: View {
    let url: URL?
    var body: some View {
        Button {
            if let url { NSWorkspace.shared.open(url) }
        } label: {
            Image(systemName: "arrow.up.forward.square")
        }
        .buttonStyle(.borderless)
        .disabled(url == nil)
        .help(url == nil ? "No run link for this job" : "Open the run on GitHub")
        .accessibilityLabel("Open run on GitHub")
    }
}
