import SwiftUI

struct PopoverView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            PopoverHeader()
            FiringAlertsList()
            if let d = model.dispatch {
                CIDispatchRow(report: d.report, receivedAt: d.receivedAt)
            } else {
                CIJobsRow()
            }
            if model.hosts.isEmpty {
                EmptyHostsView()
            } else {
                // Config order on purpose: cards that reshuffle as hosts flap are hard to find.
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(model.hosts) { host in
                            HostCard(host: host, monitor: model.monitor(for: host.id))
                        }
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(maxHeight: 640)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .frame(width: 360)
        .background(.regularMaterial)
    }
}
