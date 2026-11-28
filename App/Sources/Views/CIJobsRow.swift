import AppKit
import SwiftUI
import RackCore

/// "CI · 3 running · 2 queued" under the alerts row; expands into the running and queued jobs.
/// Shown only when some host has runners. Collapsed by default, like the alerts row.
struct CIJobsRow: View {
    @Environment(AppModel.self) private var model
    @State private var expanded = ProcessInfo.processInfo.environment["RACKGLANCE_EXPAND_CI"] == "1"

    var body: some View {
        if model.hasRunners {
            let running = model.runningJobs
            let queueOn = model.queueEnabled
            let queued = queueOn ? model.queue.queued : []
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let now = context.date
                VStack(alignment: .leading, spacing: 6) {
                    header(running: running.count, queued: queueOn ? queued.count : nil,
                           oldest: queued.compactMap { $0.waiting(now: now) }.max(), paused: queueOn && queuePaused)
                    if expanded {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 8) {
                                runningSection(running, now: now)
                                if queueOn { queuedSection(queued, now: now) }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(maxHeight: 220)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
            .animation(.easeOut(duration: 0.15), value: expanded)
        }
    }

    private var queuePaused: Bool {
        if case .paused = model.queue.status { return true }
        return false
    }

    private func header(running: Int, queued: Int?, oldest: TimeInterval?, paused: Bool) -> some View {
        let level = oldest.map(CIText.waitLevel) ?? .normal
        let summary = CIText.summary(running: running, queued: queued, oldestWait: oldest, queuePaused: paused)
        return Button {
            expanded.toggle()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "hammer.fill")
                    .foregroundStyle(running > 0 ? Color.orange : Color.secondary)
                    .accessibilityHidden(true)
                Text(summary)
                    .fontWeight(.medium)
                    .foregroundStyle(level == .normal ? Color.primary : level.color)
                    .monospacedDigit()
                    .lineLimit(1)
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(expanded ? 90 : 0))
                    .accessibilityHidden(true)
            }
            .font(.callout)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(expanded ? "Hide CI jobs" : "Show GitHub Actions jobs on your runners")
        .accessibilityLabel(summary)
        .accessibilityValue(expanded ? "Expanded" : "Collapsed")
    }

    @ViewBuilder
    private func runningSection(_ jobs: [HostCIJob], now: Date) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("Running").font(.caption.weight(.semibold))
            if jobs.isEmpty {
                Text("No jobs running").font(.caption).foregroundStyle(.secondary).padding(.leading, 8)
            }
            ForEach(jobs) { item in
                let elapsed = Formatting.uptime(item.elapsed(now: now))
                CIJobLine(url: item.job.url,
                          title: CIJobLine.title(repo: item.job.repo, workflow: item.job.workflow, job: item.job.job),
                          detail: "\(item.hostName) · \(item.job.runner)",
                          trailing: elapsed, trailingColor: .secondary,
                          help: "\(item.job.repo) run #\(item.job.runNumber), \(item.job.event) on \(item.job.ref)\nRunner \(item.job.runner) on \(item.hostName), running for \(elapsed)")
            }
        }
    }

    @ViewBuilder
    private func queuedSection(_ jobs: [CIQueuedJob], now: Date) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("Queued").font(.caption.weight(.semibold))
            if let line = QueueStatusText.line(model.queue) {
                Text(line).font(.caption).foregroundStyle(.secondary).padding(.leading, 8).lineLimit(2)
            } else if jobs.isEmpty {
                Text("Nothing waiting for a runner").font(.caption).foregroundStyle(.secondary).padding(.leading, 8)
            }
            let hosts = model.runnerNamesByHost
            ForEach(jobs) { job in
                let wait = job.waiting(now: now)
                let level = wait.map(CIText.waitLevel) ?? .normal
                let targets = CIEligibility.likelyHosts(labels: job.labels, hosts: hosts)
                let labels = job.labels.joined(separator: ", ")
                CIJobLine(url: job.url,
                          title: CIJobLine.title(repo: job.repo, workflow: job.workflow, job: job.job),
                          detail: targets.isEmpty ? labels : "\(labels) → \(targets.joined(separator: ", "))",
                          trailing: wait.map(Formatting.uptime) ?? Formatting.placeholder,
                          trailingColor: level == .normal ? .secondary : level.color,
                          help: "Waiting for a runner with labels: \(labels)."
                              + (targets.isEmpty ? "" : "\nLikely host: \(targets.joined(separator: ", ")), because a label matches its name or its runner names.")
                              + "\nOrange after 5 minutes, red after 15.")
            }
        }
    }
}

/// One job line; clicking opens the run on GitHub.
struct CIJobLine: View {
    let url: URL?
    let title: String
    let detail: String
    let trailing: String
    let trailingColor: Color
    let help: String
    @State private var hovering = false

    static func title(repo: String, workflow: String, job: String) -> String {
        let repoName = repo.split(separator: "/").last.map(String.init) ?? repo
        let parts = [repoName.isEmpty ? "unknown repo" : repoName, workflow].filter { !$0.isEmpty }
        return parts.joined(separator: " · ") + (job.isEmpty ? "" : " › \(job)")
    }

    var body: some View {
        Button {
            if let url { NSWorkspace.shared.open(url) }
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(title).lineLimit(1).truncationMode(.middle)
                    Text(detail).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
                }
                Spacer(minLength: 4)
                Text(trailing).monospacedDigit().foregroundStyle(trailingColor)
            }
            .font(.caption)
            .padding(.leading, 8)
            .padding(.vertical, 1)
            .contentShape(Rectangle())
            .background(hovering && url != nil ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.clear),
                        in: RoundedRectangle(cornerRadius: 4))
        }
        .buttonStyle(.plain)
        .disabled(url == nil)
        .onHover { hovering = $0 }
        .help(help + (url == nil ? "" : "\nClick to open on GitHub."))
        .accessibilityLabel("\(title), \(detail), \(trailing)")
        .accessibilityHint(url == nil ? "" : "Opens the run on GitHub")
    }
}

/// The one-line queue state shared by the popover and Settings; nil while it is simply working.
enum QueueStatusText {
    @MainActor
    static func line(_ queue: GitHubQueueMonitor) -> String? {
        switch queue.status {
        case .off: return "Queue off. Turn it on in Settings › General."
        case .starting: return "Checking gh…"
        case .ghMissing: return GitHubCLIError.notInstalled.message
        case .notLoggedIn: return GitHubCLIError.notAuthenticated.message
        case .noRepos: return "No repository runners reported yet."
        case .otherInstance: return "Another RackGlance instance is polling."
        case .paused(_, let until): return "Paused until \(Formatting.clockTime(until)) to spare your GitHub API limit."
        case .watching: return queue.lastError
        }
    }
}
