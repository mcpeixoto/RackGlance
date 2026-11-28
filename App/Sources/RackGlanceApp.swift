import SwiftUI
import RackCore

@main
struct RackGlanceApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        MenuBarExtra {
            PopoverView()
                .environment(model)
        } label: {
            MenuBarLabel()
                .environment(model)
                .task { DebugSnapshot.showIfRequested(model: model) }
        }
        .menuBarExtraStyle(.window)

        WindowGroup("Host", id: "host", for: UUID.self) { $hostID in
            HostDetailView(hostID: hostID)
                .environment(model)
        }

        Settings {
            SettingsView()
                .environment(model)
        }
    }
}
