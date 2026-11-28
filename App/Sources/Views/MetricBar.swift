import SwiftUI
import RackCore

/// One "CPU ▬▬▬ 87%" row of a host card.
struct MetricBar: View {
    let title: String
    let percent: Double?

    var body: some View {
        HStack(spacing: 8) {
            Text(title)
                .foregroundStyle(.secondary)
                .frame(width: 52, alignment: .leading)
            // Drawn by hand: ProgressView turns grey in inactive windows, and the menu bar
            // window is never the key window, so the warning colours would never show.
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(.quaternary)
                    Capsule().fill(UsageLevel(percent: clamped).color).frame(width: geo.size.width * clamped / 100)
                }
            }
            .frame(height: 5)
            Text(percent.map(Formatting.percent) ?? Formatting.placeholder)
                .monospacedDigit()
                .frame(width: 40, alignment: .trailing)
        }
        .font(.callout)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(percent.map(Formatting.percent) ?? "No data")
    }

    private var clamped: Double {
        guard let percent, percent.isFinite else { return 0 }
        return min(max(percent, 0), 100)
    }
}
