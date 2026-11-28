import SwiftUI
import RackCore

struct HostsSettings: View {
    @Environment(AppModel.self) private var model
    @State private var selection: UUID?
    /// nil = closed; a host with a fresh id = adding.
    @State private var editing: HostConfig?
    @State private var aliases: [String] = []

    var body: some View {
        VStack(alignment: .leading) {
            List(model.hosts, selection: $selection) { host in
                HStack {
                    StateDot(state: model.monitor(for: host.id)?.state)
                    Text(host.name)
                    Text(host.sshTarget).foregroundStyle(.secondary)
                    Spacer()
                    if !host.enabled { Text("Disabled").foregroundStyle(.secondary) }
                }
                .tag(host.id)
                .contextMenu {
                    Button("Edit…") { editing = host }
                    Button("Remove", role: .destructive) { model.removeHost(host.id) }
                }
            }
            .listStyle(.bordered)
            HStack {
                Button { editing = HostConfig(name: "", sshTarget: "") } label: { Image(systemName: "plus") }
                    .help("Add host")
                Button { selectedHost.map { model.removeHost($0.id) }; selection = nil } label: { Image(systemName: "minus") }
                    .disabled(selectedHost == nil)
                    .help("Remove host")
                Button("Edit…") { editing = selectedHost }
                    .disabled(selectedHost == nil)
                Spacer()
                Menu("Import from ~/.ssh/config") {
                    if aliases.isEmpty {
                        Text("No new hosts in ~/.ssh/config")
                    }
                    ForEach(aliases, id: \.self) { alias in
                        Button(alias) {
                            model.addHost(HostConfig(name: alias, sshTarget: alias))
                            aliases = model.importableSSHAliases()
                        }
                    }
                }
                .fixedSize()
            }
        }
        .padding()
        .onAppear { aliases = model.importableSSHAliases() }
        .sheet(item: $editing) { host in
            HostEditor(host: host, isNew: !model.hosts.contains { $0.id == host.id }) { saved in
                if model.hosts.contains(where: { $0.id == saved.id }) {
                    model.updateHost(saved)
                } else {
                    model.addHost(saved)
                }
                aliases = model.importableSSHAliases()
            }
        }
    }

    private var selectedHost: HostConfig? {
        selection.flatMap { id in model.hosts.first { $0.id == id } }
    }
}
