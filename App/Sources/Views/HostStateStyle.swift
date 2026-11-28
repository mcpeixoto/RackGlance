import SwiftUI
import RackCore

extension HostState {
    var color: Color {
        switch self {
        case .up: .green
        case .connecting: .orange
        case .unreachable: .red
        case .paused: .secondary
        }
    }

    var nsColor: NSColor {
        switch self {
        case .up: .systemGreen
        case .connecting: .systemOrange
        case .unreachable: .systemRed
        case .paused: .secondaryLabelColor
        }
    }

    var label: String {
        switch self {
        case .up: "Up"
        case .connecting: "Connecting"
        case .unreachable: "Unreachable"
        case .paused: "Paused"
        }
    }
}

extension UsageLevel {
    var color: Color {
        switch self {
        case .normal: .green
        case .elevated: .orange
        case .critical: .red
        }
    }
}
