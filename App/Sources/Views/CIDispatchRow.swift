import SwiftUI
import RackCore

/// The popover's CI row when a ci-dispatcher reports: queue by repository and the jobs running
/// on each machine. The CI Jobs window has the rest.
struct CIDispatchRow: View {
    let report: CIDispatch
    let receivedAt: Date
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @State private var expanded = ProcessInfo.processInfo.environment["RACKGLANCE_EXPAND_CI"] == "1"

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let now = report.serverNow(context.date, receivedAt: receivedAt)
            VStack(alignment: .leading, spacing: 6) {
                header(now: now)
                if expanded {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 8) {
                            queueSection(now: now)
                            runningSection(now: now)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 300)
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
        .animation(.easeOut(duration: 0.15), value: expanded)
    }

    private func header(now: Date) -> some View {
        let oldest = report.queue.compactMap { $0.waiting(now: now) }.max()
        let level = oldest.map(CIText.waitLevel) ?? .normal
        let summary = CIText.summary(running: report.running.count, queued: report.queue.count, oldestWait: oldest)
        return HStack(spacing: 6) {
            Button {
                expanded.toggle()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                        .accessibilityHidden(true)
                    Text(summary)
                        .fontWeight(.medium)
                        .foregroundStyle(level == .normal ? Color.primary : level.color)
                        .monospacedDigit()
                        .lineLimit(1)
                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(expanded ? "Hide CI jobs" : "Show the CI queue and running jobs")
            .accessibilityLabel(summary)
            .accessibilityValue(expanded ? "Expanded" : "Collapsed")
            Button {
                NSApp.activate()
                openWindow(id: "ci")
            } label: {
                Image(systemName: "macwindow")
            }
            .buttonStyle(.borderless)
            .help("Open the CI Jobs window")
            .accessibilityLabel("Open the CI Jobs window")
        }
        .font(.callout)
    }

    private func queueSection(now: Date) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("Queued").font(.caption.weight(.semibold))
            if report.queue.isEmpty {
                Text("Nothing waiting").font(.caption).foregroundStyle(.secondary).padding(.leading, 8)
            }
            ForEach(report.queueByRepo) { repo in
                let wait = repo.oldestWait(now: now)
                let level = wait.map(CIText.waitLevel) ?? .normal
                HStack(spacing: 6) {
                    Text(repo.name).lineLimit(1)
                    Text("\(repo.jobs.count)").foregroundStyle(.secondary)
                    Spacer(minLength: 4)
                    Text(wait.map(Formatting.uptime) ?? Formatting.placeholder)
                        .foregroundStyle(level == .normal ? Color.secondary : level.color)
                        .help("Longest wait")
                }
                .font(.caption)
                .monospacedDigit()
                .padding(.leading, 8)
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func runningSection(now: Date) -> some View {
        ForEach(report.machines) { machine in
            let jobs = report.running(on: machine.name)
            if !jobs.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    Text(model.displayName(machine: machine.name)).font(.caption.weight(.semibold))
                    ForEach(jobs) { job in
                        let slow = job.isSlow(now: now)
                        CIJobLine(url: job.url, title: "\(job.repoName) · \(job.title)",
                                  detail: job.typical.map { "usually \(Formatting.uptime($0))" } ?? job.branch,
                                  trailing: job.elapsed(now: now).map(Formatting.uptime) ?? Formatting.placeholder,
                                  trailingColor: slow ? .orange : .secondary,
                                  help: "\(job.repo), \(job.branch)\nRunner \(job.runner)" + (slow ? "\nTaking at least twice as long as usual." : ""))
                    }
                }
            }
        }
    }
}
