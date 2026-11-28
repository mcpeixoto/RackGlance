import AppKit
import SwiftUI
import RackCore

/// The status item. Menu bar labels drop SwiftUI colours and charts, so the tinted symbol and
/// the sparkline are drawn into NSImages.
struct MenuBarLabel: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        switch model.config.menuBarStyle {
        case .dot:
            Image(nsImage: MenuBarImage.symbol(state: model.worstState))
        case .dotAndWorstCPU:
            HStack(spacing: 3) {
                Image(nsImage: MenuBarImage.symbol(state: model.worstState))
                Text(cpuText).monospacedDigit()
            }
        case .sparkline:
            Image(nsImage: MenuBarImage.symbolWithSparkline(state: model.worstState, values: busiestCPU))
        }
    }

    /// Padded with figure spaces so the item does not shift as the value changes width.
    private var cpuText: String {
        guard let cpu = model.worstCPU, cpu.isFinite else { return "\u{2007}\u{2007}-" }
        let text = Formatting.percent(min(max(cpu, 0), 100))
        return String(repeating: "\u{2007}", count: max(0, 4 - text.count)) + text
    }

    private var busiestCPU: [Double] {
        let busiest = model.monitors.values
            .filter { $0.state == .up }
            .max { ($0.latest?.values[.cpuPercent] ?? -1) < ($1.latest?.values[.cpuPercent] ?? -1) }
        return busiest?.recent.suffix(60).compactMap { $0.values[.cpuPercent] } ?? []
    }
}

enum MenuBarImage {
    static func symbol(state: HostState?) -> NSImage {
        let base = NSImage(systemSymbolName: "server.rack", accessibilityDescription: "RackGlance") ?? NSImage()
        guard let state else {
            base.isTemplate = true
            return base
        }
        let config = NSImage.SymbolConfiguration(pointSize: 14, weight: .regular)
            .applying(.init(paletteColors: [state.nsColor]))
        let tinted = base.withSymbolConfiguration(config) ?? base
        tinted.isTemplate = false
        return tinted
    }

    /// Symbol plus a 30-point CPU line. The drawing handler runs at draw time, so labelColor
    /// resolves against the menu bar's current appearance.
    static func symbolWithSparkline(state: HostState?, values: [Double]) -> NSImage {
        let icon = symbol(state: state)
        let iconWidth = icon.size.width
        let size = NSSize(width: iconWidth + 3 + 30, height: 16)
        let image = NSImage(size: size, flipped: false) { rect in
            let iconRect = NSRect(x: 0, y: (rect.height - icon.size.height) / 2,
                                  width: iconWidth, height: icon.size.height)
            if icon.isTemplate {
                NSColor.labelColor.set()
                icon.draw(in: iconRect)
                iconRect.fill(using: .sourceAtop)
            } else {
                icon.draw(in: iconRect)
            }
            let chart = NSRect(x: iconWidth + 3, y: 2, width: 30, height: rect.height - 4)
            let points = values.filter(\.isFinite)
            guard points.count > 1 else { return true }
            let path = NSBezierPath()
            for (index, value) in points.enumerated() {
                let x = chart.minX + chart.width * Double(index) / Double(points.count - 1)
                let y = chart.minY + chart.height * min(max(value, 0), 100) / 100
                if index == 0 { path.move(to: NSPoint(x: x, y: y)) } else { path.line(to: NSPoint(x: x, y: y)) }
            }
            path.lineWidth = 1.2
            NSColor.labelColor.setStroke()
            path.stroke()
            return true
        }
        image.isTemplate = false
        return image
    }
}
