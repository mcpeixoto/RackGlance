import SwiftUI

/// A small capsule chip under a host card, e.g. "6/6 containers". `help` is both the tooltip
/// and the VoiceOver label, because the chip text alone is terse.
struct Badge: View {
    let systemImage: String
    let text: String
    var tint: Color = .secondary
    var help: String? = nil

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: systemImage).imageScale(.small)
            Text(text).lineLimit(1)
        }
        .font(.caption)
        .monospacedDigit()
        .foregroundStyle(tint)
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(.quaternary, in: Capsule())
        .fixedSize()
        .help(help ?? text)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(help ?? text)
    }
}
