import SwiftUI
import RackCore

struct HostDetailView: View {
    let hostID: UUID?
    @Environment(AppModel.self) private var model

    var body: some View {
        if let hostID, let host = model.hosts.first(where: { $0.id == hostID }) {
            let monitor = model.monitor(for: hostID)
            TabView {
                OverviewTab(hostID: hostID, cores: monitor?.info?.cores, hasGPU: !(monitor?.gpus.isEmpty ?? true))
                    .tabItem { Text("Overview") }
                ContainersTab(containers: monitor?.containers ?? [])
                    .tabItem { Text("Containers") }
                ServicesTab(failedUnits: monitor?.failedUnits ?? [])
                    .tabItem { Text("Services") }
                RunnersTab(runners: monitor?.runners ?? [])
                    .tabItem { Text("Runners") }
                DisksTab(filesystems: monitor?.filesystems ?? [])
                    .tabItem { Text("Disks") }
            }
            .padding()
            .frame(minWidth: 640, minHeight: 480)
            .navigationTitle(host.name)
            .navigationSubtitle(monitor?.state.label ?? "Disabled")
        } else {
            Text("Host not found")
                .foregroundStyle(.secondary)
                .frame(minWidth: 320, minHeight: 200)
        }
    }
}
