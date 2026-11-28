import AppKit
import Network

/// Mac sleep/wake and network reachability, translated into session pause/resume calls.
@MainActor
final class SystemEvents {
    private let onSleep: @MainActor () -> Void
    private let onWake: @MainActor () -> Void
    private let onNetworkUp: @MainActor () -> Void
    private var observers: [NSObjectProtocol] = []
    private let pathMonitor = NWPathMonitor()
    private var networkSatisfied: Bool?

    init(onSleep: @escaping @MainActor () -> Void,
         onWake: @escaping @MainActor () -> Void,
         onNetworkUp: @escaping @MainActor () -> Void) {
        self.onSleep = onSleep
        self.onWake = onWake
        self.onNetworkUp = onNetworkUp
    }

    func start() {
        let center = NSWorkspace.shared.notificationCenter
        observers.append(center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.onSleep() }
        })
        observers.append(center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.onWake() }
        })
        pathMonitor.pathUpdateHandler = { [weak self] path in
            let satisfied = path.status == .satisfied
            MainActor.assumeIsolated { self?.networkChanged(satisfied: satisfied) }
        }
        pathMonitor.start(queue: .main)
    }

    func stop() {
        let center = NSWorkspace.shared.notificationCenter
        observers.forEach(center.removeObserver)
        observers.removeAll()
        pathMonitor.cancel()
    }

    private func networkChanged(satisfied: Bool) {
        defer { networkSatisfied = satisfied }
        // The first callback only reports the current state; it is not a transition.
        guard satisfied, let was = networkSatisfied, !was else { return }
        onNetworkUp()
    }
}
