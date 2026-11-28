import SwiftUI
import RackCore

/// One host in the popover. The whole card opens the detail window.
struct HostCard: View {
    let host: HostConfig
    let monitor: HostMonitor?
    @Environment(\.openWindow) private var openWindow
    @State private var hovering = false
    @State private var retrying = false

    var body: some View {
        // A tap gesture rather than a Button: a Button label swallows clicks meant for the
        // "Retry now" button nested inside it.
        VStack(alignment: .leading, spacing: 6) {
            header
            content
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(hovering ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.background.opacity(0.5)),
                    in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.separator.opacity(hovering ? 1 : 0)))
        .contentShape(Rectangle())
        .onTapGesture(perform: openDetail)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.12), value: hovering)
        .help("Open \(host.name) details")
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Opens the detail window")
        .accessibilityAction(named: "Open details", openDetail)
    }

    private func openDetail() {
        NSApp.activate()
        openWindow(id: "host", value: host.id)
    }

    private var header: some View {
        HStack(spacing: 6) {
            StateDot(state: monitor?.state)
            Text(host.name).font(.headline).lineLimit(1)
            Spacer(minLength: 4)
            Text(statusText)
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .lineLimit(1)
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(hovering ? .secondary : .tertiary)
                .accessibilityHidden(true)
        }
    }

    @ViewBuilder
    private var content: some View {
        if let monitor {
            switch monitor.state {
            case .unreachable:
                unreachableRow(monitor)
            case .up:
                if monitor.latest != nil { HostCardMetrics(monitor: monitor) } else { SkeletonMetrics() }
            case .connecting, .paused:
                // Keep the last numbers on screen, dimmed, so a reconnect does not empty the card.
                if monitor.latest != nil {
                    HostCardMetrics(monitor: monitor)
                        .opacity(0.45)
                        .accessibilityLabel("Last known values")
                } else if monitor.state == .connecting {
                    SkeletonMetrics()
                }
            }
        }
    }

    private func unreachableRow(_ monitor: HostMonitor) -> some View {
        let raw = monitor.lastError ?? ""
        return HStack(alignment: .center, spacing: 8) {
            Image(systemName: "exclamationmark.octagon.fill")
                .foregroundStyle(.red)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(raw.isEmpty ? "Unreachable" : SSHErrorText.friendly(raw))
                    .font(.callout)
                    .lineLimit(1)
                    .truncationMode(.tail)
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    Text(monitor.lastSeen.map { "Last seen " + Formatting.relative($0, now: context.date) } ?? "Never connected")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
            .help(raw.isEmpty ? "No error reported" : raw)
            Spacer(minLength: 4)
            Button {
                retrying = true
                monitor.retryNow()
                Task {
                    try? await Task.sleep(for: .seconds(3))
                    retrying = false
                }
            } label: {
                if retrying {
                    ProgressView().controlSize(.small)
                } else {
                    Text("Retry now")
                }
            }
            .controlSize(.small)
            .disabled(retrying)
            .help("Reconnect now instead of waiting for the next attempt")
            .accessibilityLabel("Retry connecting to \(host.name)")
        }
    }

    private var statusText: String {
        guard let monitor else { return "Disabled" }
        switch monitor.state {
        case .up:
            return monitor.info.map { "Up " + Formatting.uptime($0.uptime) } ?? "Up"
        case .unreachable:
            return "Unreachable"
        case .connecting:
            return monitor.latest == nil ? "Connecting…" : "Reconnecting…"
        case .paused:
            return "Paused"
        }
    }
}

/// Placeholder rows for a host that has not sent its first frame yet.
private struct SkeletonMetrics: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            MetricBar(title: "CPU", percent: 40)
            MetricBar(title: "Memory", percent: 40)
            MetricBar(title: "Disk", percent: 40)
            Text("Load 0.0 0.0 0.0").font(.callout)
        }
        .redacted(reason: .placeholder)
        .opacity(0.6)
        .accessibilityHidden(true)
    }
}
