import SwiftUI
import RackCore

struct StateDot: View {
    /// nil means the host is disabled and has no monitor.
    let state: HostState?

    var body: some View {
        Circle()
            .fill(state?.color ?? Color.secondary)
            .frame(width: 8, height: 8)
            .help(state?.label ?? "Disabled")
    }
}
