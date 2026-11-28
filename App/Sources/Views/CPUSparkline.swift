import SwiftUI
import RackCore

/// Last hour of CPU from the monitor's in-memory samples, on a fixed 0–100% scale so 1% hugs
/// the floor and 100% fills the strip. Drawn with paths rather than Charts: it is tiny, redrawn
/// every sample, and must keep its colour in the never-key menu bar window.
struct CPUSparkline: View {
    let samples: [MetricSample]
    var height: CGFloat = 24

    private static let window: TimeInterval = 3600

    var body: some View {
        let now = Date()
        let points = samples.compactMap { sample -> (Date, Double)? in
            guard sample.timestamp >= now.addingTimeInterval(-Self.window),
                  let cpu = sample.values[.cpuPercent], cpu.isFinite else { return nil }
            return (sample.timestamp, min(max(cpu, 0), 100))
        }
        let tint = UsageLevel(percent: points.last?.1 ?? 0).color
        let start = points.first?.0 ?? now
        // Ends at the newest sample, not at now, so the line reaches the right edge.
        let span = max((points.last?.0 ?? now).timeIntervalSince(start), 1)

        VStack(alignment: .leading, spacing: 2) {
            GeometryReader { geo in
                let mapped = points.map { point in
                    CGPoint(x: geo.size.width * point.0.timeIntervalSince(start) / span,
                            y: geo.size.height * (1 - point.1 / 100))
                }
                // A single sample (first seconds after connecting) is drawn as a flat level.
                let coords = mapped.count == 1
                    ? [CGPoint(x: 0, y: mapped[0].y), CGPoint(x: geo.size.width, y: mapped[0].y)]
                    : mapped
                ZStack {
                    // Gridline at 50% so the eye has a reference on a flat line.
                    Path { p in
                        p.move(to: CGPoint(x: 0, y: geo.size.height / 2))
                        p.addLine(to: CGPoint(x: geo.size.width, y: geo.size.height / 2))
                    }
                    .stroke(.quaternary, style: StrokeStyle(lineWidth: 0.5, dash: [2, 2]))
                    if coords.count >= 2 {
                        area(coords, height: geo.size.height)
                            .fill(LinearGradient(colors: [tint.opacity(0.45), tint.opacity(0.05)],
                                                 startPoint: .top, endPoint: .bottom))
                        line(coords)
                            .stroke(tint, style: StrokeStyle(lineWidth: 1.25, lineCap: .round, lineJoin: .round))
                    }
                }
            }
            .frame(height: height)
            .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 3))
            HStack {
                Text("CPU · \(caption(span: points.count >= 2 ? span : nil))")
                Spacer()
                if let last = points.last {
                    Text("max \(Formatting.percent(points.map(\.1).max() ?? last.1))")
                        .monospacedDigit()
                }
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("CPU, last hour")
        .accessibilityValue(points.last.map { "Now \(Formatting.percent($0.1))" } ?? "No data")
    }

    /// "1h" once a full hour is buffered, otherwise the span actually shown ("12m").
    private func caption(span: TimeInterval?) -> String {
        guard let span else { return "1h" }
        if span >= Self.window - 60 { return "1h" }
        return "\(max(1, Int(span / 60)))m"
    }

    private func line(_ coords: [CGPoint]) -> Path {
        Path { p in
            p.move(to: coords[0])
            coords.dropFirst().forEach { p.addLine(to: $0) }
        }
    }

    private func area(_ coords: [CGPoint], height: CGFloat) -> Path {
        Path { p in
            p.move(to: CGPoint(x: coords[0].x, y: height))
            coords.forEach { p.addLine(to: $0) }
            p.addLine(to: CGPoint(x: coords[coords.count - 1].x, y: height))
            p.closeSubpath()
        }
    }
}
