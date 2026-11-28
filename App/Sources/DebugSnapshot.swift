import AppKit
import SwiftUI

/// Development aid: `RACKGLANCE_SHOW_POPOVER=1` also shows the popover content in a normal
/// window. Menu bar items can be hidden behind the notch when the bar is full, and a normal
/// window can be captured with `screencapture -l` for docs and checks.
@MainActor
enum DebugSnapshot {
    static var isEnabled: Bool { ProcessInfo.processInfo.environment["RACKGLANCE_SHOW_POPOVER"] == "1" }
    private static var windows: [NSWindow] = []

    static func showIfRequested(model: AppModel) {
        guard isEnabled, windows.isEmpty else { return }
        open("RackGlance Popover", NSRect(x: 200, y: 200, width: 360, height: 600),
             NSHostingView(rootView: PopoverView().environment(model)))
        // Detail of the host named in RACKGLANCE_SHOW_DETAIL, if any.
        if let name = ProcessInfo.processInfo.environment["RACKGLANCE_SHOW_DETAIL"],
           let host = model.hosts.first(where: { $0.name == name }) {
            open("RackGlance Detail", NSRect(x: 600, y: 100, width: 900, height: 760),
                 NSHostingView(rootView: HostDetailView(hostID: host.id).environment(model)))
        }
    }

    private static func open(_ title: String, _ rect: NSRect, _ view: NSView) {
        let w = NSWindow(contentRect: rect, styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        w.title = title
        w.contentView = view
        w.isReleasedWhenClosed = false
        w.makeKeyAndOrderFront(nil)
        windows.append(w)
    }
}
