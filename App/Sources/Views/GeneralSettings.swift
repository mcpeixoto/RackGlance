import SwiftUI
import RackCore

struct GeneralSettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Form {
            Picker("Menu bar", selection: Binding(get: { model.config.menuBarStyle }, set: { model.setMenuBarStyle($0) })) {
                Text("Status only").tag(MenuBarStyle.dot)
                Text("Status and CPU").tag(MenuBarStyle.dotAndWorstCPU)
                Text("CPU graph").tag(MenuBarStyle.sparkline)
            }
            Toggle("Notifications", isOn: Binding(get: { model.config.notificationsEnabled },
                                                  set: { model.setNotificationsEnabled($0) }))
            Toggle("Launch at login", isOn: Binding(get: { model.config.launchAtLogin },
                                                    set: { model.setLaunchAtLogin($0) }))
            Toggle("Show GitHub Actions queue (uses gh CLI)",
                   isOn: Binding(get: { model.config.githubQueue.enabled }, set: { model.setGitHubQueueEnabled($0) }))
                .help("Asks GitHub through your gh CLI which jobs are waiting for a runner in the repositories your runners belong to: busy repositories every \(model.config.githubQueue.pollInterval) s, idle ones about every 15 minutes. It makes at most \(GitHubBudget.defaultHourlyCap) counted API requests an hour (unchanged answers are free) and pauses while fewer than \(GitHubBudget.defaultPauseBelow) are left on your account. RackGlance stores no token.")
            if model.queueEnabled {
                QueueSettingsStatus(queue: model.queue)
            }
            if let error = model.launchAtLoginError {
                Text(error).font(.caption).foregroundStyle(.red)
            }
            if let error = model.configError {
                Text("Could not save settings: \(error)").font(.caption).foregroundStyle(.red)
            }
            if let error = model.storeError {
                Text("History unavailable: \(error)").font(.caption).foregroundStyle(.red)
            }
            if let url = URL(string: "https://github.com/mcpeixoto/RackGlance") {
                Link("RackGlance on GitHub", destination: url)
            }
        }
        .formStyle(.grouped)
    }
}

/// gh found / not logged in / watching N repos / last error, under the queue toggle.
private struct QueueSettingsStatus: View {
    let queue: GitHubQueueMonitor

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Label(headline, systemImage: symbol)
                .foregroundStyle(color)
            if let path = queue.ghPath {
                Text("gh found at \(path)").foregroundStyle(.secondary)
            }
            if !queue.unsupportedOrgs.isEmpty {
                Text("Organisation runners not watched: \(queue.unsupportedOrgs.joined(separator: ", "))")
                    .foregroundStyle(.secondary)
            }
            if queue.isRunning, queue.spentLastHour > 0 {
                Text("\(queue.spentLastHour) of \(queue.hourlyCap) API requests used in the last hour")
                    .foregroundStyle(.secondary)
            }
            if case .watching = queue.status, let error = queue.lastError {
                Text("Last error: \(error)").foregroundStyle(.orange)
            }
        }
        .font(.caption)
        .textSelection(.enabled)
    }

    private var headline: String {
        switch queue.status {
        case .off: "Off"
        case .starting: "Checking gh…"
        case .ghMissing: GitHubCLIError.notInstalled.message
        case .notLoggedIn: GitHubCLIError.notAuthenticated.message
        case .noRepos: "No repository runners reported by your hosts yet."
        case .otherInstance: "Another RackGlance instance is polling."
        case .paused(let reason, let until):
            switch reason {
            case .quotaLow: "Paused: GitHub API budget low, resumes \(Formatting.clockTime(until))"
            case .ownCap: "Paused: hourly request cap reached, resumes \(Formatting.clockTime(until))"
            case .backingOff: "Paused: GitHub asked to slow down, resumes \(Formatting.clockTime(until))"
            }
        case .watching(let n):
            "Watching \(Formatting.count(n, "repository", "repositories"))"
                + (queue.lastPoll.map { ", checked " + Formatting.relative($0) } ?? "")
        }
    }

    private var symbol: String {
        switch queue.status {
        case .watching: queue.lastError == nil ? "checkmark.circle" : "exclamationmark.triangle"
        case .ghMissing, .notLoggedIn: "exclamationmark.triangle"
        case .paused: "pause.circle"
        default: "clock"
        }
    }

    private var color: Color {
        switch queue.status {
        case .watching: queue.lastError == nil ? .secondary : .orange
        case .ghMissing, .notLoggedIn: .orange
        default: .secondary
        }
    }
}
