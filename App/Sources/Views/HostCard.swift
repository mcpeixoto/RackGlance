import SwiftUI
import RackCore

/// One host in the popover. The whole card opens the detail window.
struct HostCard: View {
    let host: HostConfig
    let monitor: HostMonitor?
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button {
            NSApp.activate()
            openWindow(id: "host", value: host.id)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                header
                // A host that never answered has nothing to show but its error.
                if let monitor, monitor.latest != nil {
                    HostCardMetrics(monitor: monitor)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.background.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                StateDot(state: monitor?.state)
                Text(host.name).font(.headline).lineLimit(1)
                Spacer()
                Text(statusText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            if let monitor, monitor.state == .unreachable, let error = monitor.lastError {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .help(error)
            }
        }
    }

    private var statusText: String {
        guard let monitor else { return "Disabled" }
        switch monitor.state {
        case .up:
            return monitor.info.map { "Up " + Formatting.uptime($0.uptime) } ?? "Up"
        case .unreachable:
            return monitor.lastSeen.map { "Seen " + Formatting.relative($0) } ?? "Unreachable"
        case .connecting, .paused:
            return monitor.state.label
        }
    }
}
