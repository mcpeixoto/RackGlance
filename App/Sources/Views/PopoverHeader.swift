import SwiftUI
import RackCore

struct PopoverHeader: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 1) {
                Text("RackGlance").font(.headline)
                if !model.monitors.isEmpty { summary }
            }
            Spacer()
            Button {
                NSApp.activate()
                openSettings()
            } label: {
                Image(systemName: "gearshape")
            }
            .buttonStyle(.borderless)
            .help("Settings")
            .accessibilityLabel("Settings")
            Button {
                NSApp.terminate(nil)
            } label: {
                Image(systemName: "power")
            }
            .buttonStyle(.borderless)
            .help("Quit RackGlance")
            .accessibilityLabel("Quit RackGlance")
        }
    }

    private var summary: some View {
        let monitors = Array(model.monitors.values)
        let up = monitors.filter { $0.state == .up }.count
        let newest = monitors.compactMap(\.lastSeen).max()
        return TimelineView(.periodic(from: .now, by: 1)) { context in
            HStack(spacing: 4) {
                Text(Formatting.hostsUp(up, of: monitors.count))
                if let newest {
                    Text("·")
                    Text("updated " + Formatting.relative(newest, now: context.date))
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .monospacedDigit()
        }
    }
}
