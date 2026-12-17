import AppKit
import SwiftUI
import RackCore

/// Everything the ci-dispatcher knows: what waits, by repository, and what each machine is
/// running and has finished.
struct CIWindow: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Group {
            if let d = model.dispatch {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    let now = d.report.serverNow(context.date, receivedAt: d.receivedAt)
                    let age = context.date.timeIntervalSince(d.receivedAt)
                    HStack(alignment: .top, spacing: 0) {
                        QueueColumn(report: d.report, now: now)
                            .frame(width: 320)
                        Divider()
                        ScrollView {
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 14, alignment: .top)],
                                      alignment: .leading, spacing: 14) {
                                ForEach(d.report.machines) { machine in
                                    MachineCard(report: d.report, machine: machine, now: now,
                                                title: model.displayName(machine: machine.name))
                                }
                            }
                            .padding()
                        }
                    }
                    .navigationSubtitle(age > 120 ? "Last update \(Formatting.relative(d.receivedAt, now: context.date))" : "")
                }
            } else {
                ContentUnavailableView("No CI data", systemImage: "hammer",
                                       description: Text("This window shows the queue of a ci-dispatcher running on one of your hosts."))
            }
        }
        .frame(minWidth: 680, minHeight: 420)
        .navigationTitle("CI Jobs")
    }
}

private struct QueueColumn: View {
    let report: CIDispatch
    let now: Date

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 6) {
                    Text("Queue").font(.headline)
                    Text("\(report.queue.count)").foregroundStyle(.secondary).monospacedDigit()
                }
                if report.queue.isEmpty {
                    Text("Nothing is waiting for a runner.").font(.callout).foregroundStyle(.secondary)
                }
                ForEach(report.queueByRepo) { repo in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text(repo.name).font(.callout.weight(.semibold))
                            Text("\(repo.jobs.count)").font(.callout).foregroundStyle(.secondary).monospacedDigit()
                        }
                        .accessibilityElement(children: .combine)
                        ForEach(repo.jobs) { job in
                            let wait = job.waiting(now: now)
                            let level = wait.map(CIText.waitLevel) ?? .normal
                            CIJobLine(url: job.url, title: job.title, detail: job.branch.isEmpty ? job.labels.joined(separator: ", ") : job.branch,
                                      trailing: wait.map(Formatting.uptime) ?? Formatting.placeholder,
                                      trailingColor: level == .normal ? .secondary : level.color,
                                      help: "\(job.repo)\nWaiting for a runner with labels: \(job.labels.joined(separator: ", "))")
                        }
                    }
                }
            }
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct MachineCard: View {
    let report: CIDispatch
    let machine: CIDispatch.Machine
    let now: Date
    let title: String

    var body: some View {
        let running = report.running(on: machine.name)
        let recent = report.recent(on: machine.name)
        let failed = recent.filter { $0.result == .failed }.count
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Text(title).font(.headline)
                Spacer()
                Text(load(running.count)).font(.callout).foregroundStyle(.secondary).monospacedDigit()
            }
            .accessibilityElement(children: .combine)
            VStack(alignment: .leading, spacing: 4) {
                Text("Running").font(.caption.weight(.semibold))
                if running.isEmpty {
                    Text("No job running").font(.caption).foregroundStyle(.secondary).padding(.leading, 8)
                }
                ForEach(running) { job in
                    let slow = job.isSlow(now: now)
                    CIJobLine(url: job.url, title: "\(job.repoName) · \(job.title)",
                              detail: [job.typical.map { "usually \(Formatting.uptime($0))" } ?? "", job.branch]
                                  .filter { !$0.isEmpty }.joined(separator: " · "),
                              trailing: job.elapsed(now: now).map(Formatting.uptime) ?? Formatting.placeholder,
                              trailingColor: slow ? .orange : .secondary,
                              help: "\(job.repo)\nRunner \(job.runner)" + (slow ? "\nTaking at least twice as long as usual." : ""))
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(failed > 0 ? "Finished · \(failed) of \(recent.count) failed" : "Finished").font(.caption.weight(.semibold))
                if recent.isEmpty {
                    Text("None recorded yet").font(.caption).foregroundStyle(.secondary).padding(.leading, 8)
                }
                ForEach(recent) { job in
                    HStack(spacing: 2) {
                        CIResultIcon(result: job.result).font(.caption)
                        CIJobLine(url: job.url, title: "\(job.repoName) · \(job.title)",
                                  detail: [job.completed.map { Formatting.relative($0, now: now) } ?? "", job.branch]
                                      .filter { !$0.isEmpty }.joined(separator: " · "),
                                  trailing: job.duration.map(Formatting.uptime) ?? Formatting.placeholder,
                                  trailingColor: .secondary, help: "\(job.repo)\nRunner \(job.runner)")
                    }
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
    }

    private func load(_ running: Int) -> String {
        if machine.online == false { return "Offline" }
        return machine.cap.map { "\(running) of \($0)" } ?? "\(running) running"
    }
}
