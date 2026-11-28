import SwiftUI

struct EmptyHostsView: View {
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "server.rack")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
            Text("No hosts yet").font(.headline)
            Button("Add host…") {
                NSApp.activate()
                openSettings()
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
    }
}
