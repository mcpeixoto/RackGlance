import Foundation
import Observation
import RackCore
import RackSSH
import RackStore
import ServiceManagement

/// Root state of the app: config, one HostMonitor per enabled host, the shared metric store
/// and the single AlertEngine every monitor feeds.
@MainActor @Observable
final class AppModel {
    private(set) var config: AppConfig
    /// Keyed by host id; only enabled hosts have a monitor.
    private(set) var monitors: [UUID: HostMonitor] = [:]
    /// Alerts currently firing, keyed by the same identifier the notification uses.
    private(set) var firingAlerts: [String: AlertEvent] = [:]
    /// Set when the history database could not be opened; live monitoring still works without it.
    private(set) var storeError: String?
    private(set) var configError: String?
    private(set) var launchAtLoginError: String?
    /// Jobs waiting on GitHub for a runner; idle unless the user opted in.
    @ObservationIgnored private(set) var queue: GitHubQueueMonitor!

    @ObservationIgnored private let configStore: ConfigStore
    @ObservationIgnored private let store: MetricStore?
    @ObservationIgnored private var engine: AlertEngine
    @ObservationIgnored private let notifier = Notifier()
    @ObservationIgnored private var systemEvents: SystemEvents?
    @ObservationIgnored private var maintenanceTask: Task<Void, Never>?
    @ObservationIgnored private var outageTask: Task<Void, Never>?

    init(configStore: ConfigStore = ConfigStore()) {
        self.configStore = configStore
        let config = configStore.load()
        self.config = config
        self.engine = AlertEngine(rules: config.rules)

        var openError: String?
        let storePath = configStore.directory.appendingPathComponent("metrics.sqlite3").path
        do {
            try FileManager.default.createDirectory(at: configStore.directory, withIntermediateDirectories: true)
            self.store = try MetricStore(path: storePath)
        } catch {
            self.store = nil
            openError = String(describing: error)
        }
        self.storeError = openError

        for host in config.hosts where host.enabled { startMonitor(for: host) }
        let lockPath = configStore.directory.appendingPathComponent("github-queue.lock").path
        queue = GitHubQueueMonitor(interval: config.githubQueue.pollInterval, lockPath: lockPath,
                                   runners: { [weak self] in self?.ciRunners ?? [] },
                                   ciActivity: { [weak self] in self?.ciActivity ?? ([], []) })
        if queueEnabled { queue.start(interval: config.githubQueue.pollInterval) }
        startMaintenance()
        startOutageClock()
        let events = SystemEvents(
            onSleep: { [weak self] in self?.monitors.values.forEach { $0.pause() } },
            onWake: { [weak self] in self?.monitors.values.forEach { $0.resume() } },
            onNetworkUp: { [weak self] in self?.monitors.values.forEach { $0.resumeIfUnreachable() } })
        events.start()
        self.systemEvents = events
    }

    // MARK: - Hosts

    var hosts: [HostConfig] { config.hosts }

    func monitor(for hostID: UUID) -> HostMonitor? { monitors[hostID] }

    func addHost(_ host: HostConfig) {
        config.hosts.append(host)
        persist()
        if host.enabled { startMonitor(for: host) }
    }

    func updateHost(_ host: HostConfig) {
        guard let index = config.hosts.firstIndex(where: { $0.id == host.id }) else { return }
        config.hosts[index] = host
        persist()
        stopMonitor(for: host.id)
        if host.enabled { startMonitor(for: host) }
    }

    func removeHost(_ hostID: UUID) {
        config.hosts.removeAll { $0.id == hostID }
        config.rules.removeAll { $0.hostID == hostID }
        engine.rules = config.rules
        persist()
        stopMonitor(for: hostID)
        if let store {
            Task.detached(priority: .utility) { try? store.deleteHost(hostID) }
        }
    }

    /// Aliases from ~/.ssh/config not already used as a host's ssh target.
    func importableSSHAliases() -> [String] {
        let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".ssh/config")
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        let taken = Set(config.hosts.map(\.sshTarget))
        return SSHConfigImport.hostAliases(from: text).filter { !taken.contains($0) }
    }

    // MARK: - History and summary

    func history(hostID: UUID, key: MetricKey, range: ClosedRange<Date>) async -> [SeriesPoint] {
        guard let store else { return [] }
        let resolution = MetricStore.resolution(for: range.upperBound.timeIntervalSince(range.lowerBound))
        let from = range.lowerBound, to = range.upperBound
        return await Task.detached(priority: .userInitiated) {
            (try? store.series(hostID: hostID, key: key, from: from, to: to, resolution: resolution)) ?? []
        }.value
    }

    /// Menu bar dot: unreachable > connecting > up > paused; nil with no enabled hosts.
    var worstState: HostState? {
        monitors.values.map(\.state).max { Self.severity($0) < Self.severity($1) }
    }

    /// Highest current CPU across hosts that are up; nil when none reports CPU yet.
    var worstCPU: Double? {
        monitors.values.filter { $0.state == .up }.compactMap { $0.latest?.values[.cpuPercent] }.max()
    }

    private static func severity(_ state: HostState) -> Int {
        switch state {
        case .paused: 0
        case .up: 1
        case .connecting: 2
        case .unreachable: 3
        }
    }

    // MARK: - CI

    /// The newest ci-dispatcher report and when it arrived; nil when no host runs one.
    var dispatch: (report: CIDispatch, receivedAt: Date)? {
        monitors.values.compactMap { m in m.dispatch.flatMap { d in m.dispatchReceivedAt.map { (d, $0) } } }
            .max { $0.1 < $1.1 }
            .map { (report: $0.0, receivedAt: $0.1) }
    }

    /// A host's jobs: from the dispatcher when it knows the machine (single-use runners leave no
    /// logs behind to read), else from the runner logs on the host.
    func ciStatus(for host: HostConfig) -> (status: CIStatus, receivedAt: Date?)? {
        let monitor = monitors[host.id]
        if let d = dispatch, let machine = d.report.machine(hostName: host.name, sshTarget: host.sshTarget) {
            return (d.report.status(on: machine.name, runners: monitor?.ci?.runners ?? []), d.receivedAt)
        }
        return monitor?.ci.map { ($0, monitor?.ciReceivedAt) }
    }

    /// What the user calls a machine, when it is one of the monitored hosts.
    func displayName(machine: String) -> String {
        guard let d = dispatch?.report else { return machine }
        return hosts.first { d.machine(hostName: $0.name, sshTarget: $0.sshTarget)?.name == machine }?.name ?? machine
    }

    /// Every runner identity any host reported, for the repos the queue watches.
    var ciRunners: [CIRunner] {
        monitors.values.flatMap { $0.ci?.runners ?? [] }
    }

    /// Any host has runner processes, so the popover shows its CI row.
    var hasRunners: Bool {
        monitors.values.contains { !$0.runners.isEmpty || !($0.ci?.runners.isEmpty ?? true) }
    }

    /// Running jobs across hosts in config order, longest-running first within a host.
    var runningJobs: [HostCIJob] {
        hosts.compactMap { host -> [HostCIJob]? in
            guard let m = monitors[host.id], let ci = m.ci else { return nil }
            let at = m.ciReceivedAt ?? Date()
            return ci.running.sorted { $0.elapsed > $1.elapsed }
                .map { HostCIJob(hostID: host.id, hostName: host.name, job: $0, receivedAt: at) }
        }.flatMap { $0 }
    }

    /// Host names and their runner names, for guessing where a queued job will land.
    var runnerNamesByHost: [(name: String, runners: [String])] {
        hosts.compactMap { host in
            guard let m = monitors[host.id] else { return nil }
            let names = (m.ci?.runners.map(\.name) ?? []) + m.runners.map(\.name)
            return (host.name, names)
        }
    }

    /// Running and recently finished jobs on every host, for picking the busy repositories.
    var ciActivity: (running: [CIJob], finished: [CIFinishedJob]) {
        let all = monitors.values.compactMap(\.ci)
        return (all.flatMap(\.running), all.flatMap(\.finished))
    }

    /// Enabled in config; `RACKGLANCE_GITHUB_QUEUE=1` turns it on and `=0` off for this process only.
    var queueEnabled: Bool {
        GitHubQueueConfig.isEnabled(configured: config.githubQueue.enabled,
                                    environment: ProcessInfo.processInfo.environment)
    }

    func setGitHubQueueEnabled(_ enabled: Bool) {
        config.githubQueue.enabled = enabled
        persist()
        if queueEnabled { queue.start(interval: config.githubQueue.pollInterval) } else { queue.stop() }
    }

    // MARK: - Settings

    func setRules(_ rules: [AlertRule]) {
        config.rules = rules
        engine.rules = rules
        persist()
    }

    func setMenuBarStyle(_ style: MenuBarStyle) {
        config.menuBarStyle = style
        persist()
    }

    func setNotificationsEnabled(_ enabled: Bool) {
        config.notificationsEnabled = enabled
        persist()
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            launchAtLoginError = nil
            config.launchAtLogin = enabled
            persist()
        } catch {
            launchAtLoginError = error.localizedDescription
        }
    }

    // MARK: - Internals

    private func persist() {
        do {
            try configStore.save(config)
            configError = nil
        } catch {
            configError = error.localizedDescription
        }
    }

    private func startMonitor(for host: HostConfig) {
        var options = SSHSessionOptions()
        options.environment = ["PATH": ToolPath.extended(ProcessInfo.processInfo.environment["PATH"])]
        let monitor = HostMonitor(host: host, store: store, options: options) { [weak self] hostID, update in
            self?.handle(update, from: hostID)
        }
        monitors[host.id] = monitor
        monitor.start()
    }

    private func stopMonitor(for hostID: UUID) {
        monitors.removeValue(forKey: hostID)?.stop()
        engine.removeHost(hostID)
        firingAlerts = firingAlerts.filter { $0.value.hostID != hostID }
    }

    private func handle(_ update: MonitorUpdate, from hostID: UUID) {
        // A stopped monitor can still deliver one last event; it must not resurrect alert state.
        guard monitors[hostID] != nil else { return }
        let events: [AlertEvent]
        switch update {
        case .state(let state, let at):
            events = engine.ingest(hostID: hostID, state: state, at: at)
        case .sample(let sample):
            events = engine.ingest(hostID: hostID, sample: sample)
        case .slowSections(let containers, let failedUnits, let at):
            events = engine.ingest(hostID: hostID, containers: containers, failedUnits: failedUnits, at: at)
        }
        events.forEach(deliver)
    }

    private func deliver(_ event: AlertEvent) {
        let key = Notifier.identifier(for: event)
        if event.firing { firingAlerts[key] = event } else { firingAlerts[key] = nil }
        guard config.notificationsEnabled else { return }
        let name = config.hosts.first { $0.id == event.hostID }?.name ?? "Host"
        var rule: AlertRule?
        if case .metric(let ruleID, _, _, _) = event.kind { rule = config.rules.first { $0.id == ruleID } }
        notifier.post(event, hostName: name, rule: rule)
    }

    /// The engine only measures an outage when told the state again, and a session in backoff
    /// may stay silent for a minute, so unreachable hosts are re-reported on a clock.
    private func startOutageClock() {
        outageTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(15))
                guard let self else { return }
                let now = Date()
                for (id, monitor) in self.monitors where monitor.state == .unreachable {
                    self.engine.ingest(hostID: id, state: .unreachable, at: now).forEach(self.deliver)
                }
            }
        }
    }

    private func startMaintenance() {
        guard let store else { return }
        maintenanceTask = Task.detached(priority: .background) {
            while !Task.isCancelled {
                try? store.maintain(now: Date())
                try? await Task.sleep(for: .seconds(3600))
            }
        }
    }
}
