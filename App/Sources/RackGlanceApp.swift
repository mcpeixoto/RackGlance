import SwiftUI
import RackCore

@main
struct RackGlanceApp: App {
    var body: some Scene {
        MenuBarExtra("RackGlance", systemImage: "server.rack") {
            Text("RackGlance").padding()
        }
        .menuBarExtraStyle(.window)
    }
}
