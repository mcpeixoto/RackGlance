import SwiftUI

struct PopoverHeader: View {
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        HStack {
            Text("RackGlance").font(.headline)
            Spacer()
            Button {
                NSApp.activate()
                openSettings()
            } label: {
                Image(systemName: "gearshape")
            }
            .buttonStyle(.borderless)
            .help("Settings")
            Button {
                NSApp.terminate(nil)
            } label: {
                Image(systemName: "power")
            }
            .buttonStyle(.borderless)
            .help("Quit RackGlance")
        }
    }
}
