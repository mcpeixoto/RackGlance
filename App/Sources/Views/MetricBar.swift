import SwiftUI
import RackCore

/// One "CPU ▬▬▬ 87%" row of a host card.
struct MetricBar: View {
    let title: String
    let percent: Double?
    /// Replaces the percentage on the right, e.g. "12.4 / 31.2 GB"; the bar still shows `percent`.
    var value: String? = nil
    var help: String? = nil

    /// Wide enough for "123.4 / 251.5 GB", and the same on every row so the bars line up.
    static let valueWidth: CGFloat = 96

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
            Text(valueText)
                .monospacedDigit()
                .lineLimit(1)
                .frame(width: Self.valueWidth, alignment: .trailing)
        }
        .font(.callout)
        .help(help ?? "")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(percent == nil && value == nil ? "No data" : accessibilityText)
    }

    private var valueText: String {
        value ?? percent.map(Formatting.percent) ?? Formatting.placeholder
    }

    private var accessibilityText: String {
        [value, percent.map(Formatting.percent)].compactMap { $0 }.joined(separator: ", ")
    }

    private var clamped: Double {
        guard let percent, percent.isFinite else { return 0 }
        return min(max(percent, 0), 100)
    }
}
