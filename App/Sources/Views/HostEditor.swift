import SwiftUI
import RackCore

struct HostEditor: View {
    @State var host: HostConfig
    let isNew: Bool
    let onSave: (HostConfig) -> Void
    @Environment(\.dismiss) private var dismiss

    private var trimmedName: String { host.name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var trimmedTarget: String { host.sshTarget.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(isNew ? "Add host" : "Edit host").font(.headline)
            Form {
                TextField("Name", text: $host.name)
                TextField("SSH target", text: $host.sshTarget, prompt: Text("user@server or ssh alias"))
                Stepper(value: $host.interval, in: 2...60) {
                    Text("Interval: \(host.interval) s").monospacedDigit()
                }
                Toggle("Enabled", isOn: $host.enabled)
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(isNew ? "Add" : "Save") {
                    var saved = host
                    saved.name = trimmedName
                    saved.sshTarget = trimmedTarget
                    onSave(saved)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(trimmedName.isEmpty || trimmedTarget.isEmpty)
            }
        }
        .padding()
        .frame(width: 380)
    }
}
