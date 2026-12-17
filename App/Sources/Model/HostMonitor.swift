import Foundation
import Observation
import RackCore
import RackSSH
import RackStore

/// What a monitor reports upward so AppModel can feed its single AlertEngine.
enum MonitorUpdate: Sendable {
    case state(HostState, at: Date)
    case sample(MetricSample)
    case slowSections(containers: [Container]?, failedUnits: [FailedUnit]?, at: Date)
}

/// Live view of one host: owns its SSH session and turns raw frames into the values the UI shows.
@MainActor @Observable
final class HostMonitor: Identifiable {
    static let recentCapacity = 720

    let host: HostConfig
    nonisolated var id: UUID { host.id }

    private(set) var state: HostState = .connecting
    private(set) var lastError: String?
    private(set) var lastSeen: Date?
    private(set) var info: HostInfo?
    private(set) var latest: MetricSample?
    /// Last `recentCapacity` samples, oldest first; in memory only, for sparklines.
    private(set) var recent: [MetricSample] = []
    private(set) var filesystems: [Filesystem] = []
    private(set) var gpus: [GPUStat] = []
    private(set) var mem: MemInfo?
    /// From the last slow tick: largest processes by RSS, and processes holding GPU memory.
    private(set) var topMemory: [TopProcess] = []
    private(set) var gpuProcesses: [GPUProcess] = []
    private(set) var processesReceivedAt: Date?
    private(set) var runners: [RunnerStatus] = []
    private(set) var containers: [Container] = []
    private(set) var failedUnits: [FailedUnit] = []
    /// From the last slow tick; nil until one arrives or on hosts without runners.
    private(set) var ci: CIStatus?
    /// When `ci` arrived, so running jobs' elapsed time can keep counting between slow ticks.
    private(set) var ciReceivedAt: Date?

    /// Set on the host that runs a ci-dispatcher.
    private(set) var dispatch: CIDispatch?
    private(set) var dispatchReceivedAt: Date?

    @ObservationIgnored private let session: SSHSession
    @ObservationIgnored private let store: MetricStore?
    @ObservationIgnored private let onUpdate: @MainActor (UUID, MonitorUpdate) -> Void
    @ObservationIgnored private var previous: Snapshot?
    @ObservationIgnored private var eventTask: Task<Void, Never>?

    init(host: HostConfig, store: MetricStore?, options: SSHSessionOptions = .init(),
         onUpdate: @escaping @MainActor (UUID, MonitorUpdate) -> Void) {
        self.host = host
        self.store = store
        self.onUpdate = onUpdate
        self.session = SSHSession(host: host, options: options)
    }

    func start() {
        guard eventTask == nil else { return }
        let session = session
        eventTask = Task { [weak self] in
            let stream = await session.events()
            for await event in stream {
                guard let self else { return }
                self.handle(event)
            }
        }
    }

    func stop() {
        eventTask?.cancel()
        eventTask = nil
        let session = session
        Task { await session.stop() }
        setState(.paused)
    }

    func pause() {
        let session = session
        Task { await session.pause() }
    }

    func resume() {
        let session = session
        Task { await session.resume() }
    }

    /// "Retry now" in the popover: restart ssh immediately instead of waiting out the backoff.
    /// The session resets its backoff whenever its loop restarts, so this is the same cheap
    /// path a wake from sleep takes.
    func retryNow() {
        guard state != .up else { return }
        resume()
    }

    /// Network came back: only hosts that are failing need a nudge; a healthy stream is left alone.
    func resumeIfUnreachable() {
        guard state == .unreachable || state == .connecting else { return }
        resume()
    }

    private func handle(_ event: SessionEvent) {
        switch event {
        case .state(let newState):
            setState(newState)
        case .error(let message):
            lastError = message
        case .snapshot(let snapshot):
            ingest(snapshot)
        }
    }

    private func setState(_ reported: HostState) {
        let newState = visibleState(current: state, reported: reported)
        if newState == .up { lastError = nil }
        // Rates across an outage would average over the gap and look like a dip or spike.
        if newState != .up { previous = nil }
        guard newState != state else { return }
        state = newState
        onUpdate(host.id, .state(newState, at: Date()))
    }

    private func ingest(_ snapshot: Snapshot) {
        let sample = MetricsDeriver.derive(previous: previous, current: snapshot)
        previous = snapshot
        lastSeen = Date()
        if let host = snapshot.host { info = host }
        filesystems = snapshot.filesystems
        gpus = snapshot.gpus
        if let m = snapshot.mem { mem = m }
        if let t = snapshot.topMemory {
            topMemory = t
            processesReceivedAt = Date()
        }
        if let g = snapshot.gpuProcesses { gpuProcesses = g }
        runners = snapshot.runners
        if let c = snapshot.containers { containers = c }
        if let f = snapshot.failedUnits { failedUnits = f }
        if let c = snapshot.ci {
            ci = c
            ciReceivedAt = Date()
        } else if snapshot.containers != nil || snapshot.failedUnits != nil, snapshot.runners.isEmpty {
            // A slow tick without @@ci means the runners are gone.
            ci = nil
        }

        if let d = snapshot.dispatch {
            dispatch = d
            dispatchReceivedAt = Date()
        }

        latest = sample
        recent.append(sample)
        if recent.count > Self.recentCapacity { recent.removeFirst(recent.count - Self.recentCapacity) }

        if let store {
            let hostID = host.id
            // SQLite work blocks on the store's queue; keep it off the main actor.
            Task.detached(priority: .utility) { try? store.insert(hostID: hostID, sample: sample) }
        }

        onUpdate(host.id, .sample(sample))
        if snapshot.containers != nil || snapshot.failedUnits != nil {
            onUpdate(host.id, .slowSections(containers: snapshot.containers, failedUnits: snapshot.failedUnits, at: snapshot.timestamp))
        }
    }
}
