import SwiftUI
import RackCore

struct GeneralSettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Form {
            Picker("Menu bar", selection: Binding(get: { model.config.menuBarStyle }, set: { model.setMenuBarStyle($0) })) {
                Text("Status only").tag(MenuBarStyle.dot)
                Text("Status and CPU").tag(MenuBarStyle.dotAndWorstCPU)
                Text("CPU graph").tag(MenuBarStyle.sparkline)
            }
            Toggle("Notifications", isOn: Binding(get: { model.config.notificationsEnabled },
                                                  set: { model.setNotificationsEnabled($0) }))
            Toggle("Launch at login", isOn: Binding(get: { model.config.launchAtLogin },
                                                    set: { model.setLaunchAtLogin($0) }))
            if let error = model.launchAtLoginError {
                Text(error).font(.caption).foregroundStyle(.red)
            }
            if let error = model.configError {
                Text("Could not save settings: \(error)").font(.caption).foregroundStyle(.red)
            }
            if let error = model.storeError {
                Text("History unavailable: \(error)").font(.caption).foregroundStyle(.red)
            }
            if let url = URL(string: "https://github.com/mcpeixoto/RackGlance") {
                Link("RackGlance on GitHub", destination: url)
            }
        }
        .formStyle(.grouped)
    }
}
