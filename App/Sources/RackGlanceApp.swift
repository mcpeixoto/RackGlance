import SwiftUI
import RackCore

@main
struct RackGlanceApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        MenuBarExtra("RackGlance", systemImage: "server.rack") {
            Text("RackGlance").padding()
                .environment(model)
        }
        .menuBarExtraStyle(.window)
    }
}
