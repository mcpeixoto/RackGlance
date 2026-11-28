import SwiftUI

struct PopoverView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            PopoverHeader()
            FiringAlertsList()
            if model.hosts.isEmpty {
                EmptyHostsView()
            } else {
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(model.hosts) { host in
                            HostCard(host: host, monitor: model.monitor(for: host.id))
                        }
                    }
                }
                .frame(maxHeight: 540)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .frame(width: 360)
        .frame(maxHeight: 600)
        .background(.regularMaterial)
    }
}
