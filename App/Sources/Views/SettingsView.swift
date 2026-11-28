import SwiftUI

struct SettingsView: View {
    var body: some View {
        TabView {
            HostsSettings()
                .tabItem { Label("Hosts", systemImage: "server.rack") }
            AlertsSettings()
                .tabItem { Label("Alerts", systemImage: "bell") }
            GeneralSettings()
                .tabItem { Label("General", systemImage: "gearshape") }
        }
        .frame(width: 560, height: 420)
    }
}
