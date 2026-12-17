import AppKit
import SwiftUI

/// Development aid: `RACKGLANCE_SHOW_POPOVER=1` also shows the popover content in a normal
/// window. Menu bar items can be hidden behind the notch when the bar is full, and a normal
/// window can be captured with `screencapture -l` for docs and checks.
///
/// `RACKGLANCE_SHOW_DETAIL=<host name>` opens that host's detail window too (case-insensitive),
/// `RACKGLANCE_SHOW_DETAIL_TAB=<overview|processes|containers|services|runners|disks>` picks its tab,
/// `RACKGLANCE_SHOW_DETAIL_RANGE=<1h|24h|7d|30d>` its history range, and
/// `RACKGLANCE_APPEARANCE=dark|light` forces the appearance for screenshots.
/// `RACKGLANCE_GITHUB_QUEUE=1` polls the GitHub queue for this run without saving the setting
/// (still within the request budget), `RACKGLANCE_GITHUB_QUEUE=0` keeps it off for this run,
/// `RACKGLANCE_EXPAND_CI=1` starts the popover's CI row expanded, and `RACKGLANCE_SHOW_CI=1`
/// opens the CI Jobs window.
@MainActor
enum DebugSnapshot {
    private static var environment: [String: String] { ProcessInfo.processInfo.environment }
    static var isEnabled: Bool { environment["RACKGLANCE_SHOW_POPOVER"] == "1" }
    private static var windows: [NSWindow] = []
    private static var started = false

    static func showIfRequested(model: AppModel) {
        guard isEnabled, !started else { return }
        started = true
        switch environment["RACKGLANCE_APPEARANCE"]?.lowercased() {
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        default: break
        }
        open("RackGlance Popover", NSRect(x: 200, y: 200, width: 360, height: 600),
             NSHostingView(rootView: PopoverView().environment(model)))
        if environment["RACKGLANCE_SHOW_CI"] == "1" {
            open("CI Jobs", NSRect(x: 580, y: 120, width: 980, height: 700), NSHostingView(rootView: CIWindow().environment(model)))
        }
        guard let name = environment["RACKGLANCE_SHOW_DETAIL"], !name.isEmpty else { return }
        let tab = environment["RACKGLANCE_SHOW_DETAIL_TAB"].flatMap(DetailTab.init(name:))
        let range = environment["RACKGLANCE_SHOW_DETAIL_RANGE"].flatMap(HistoryRange.init(rawValue:))
        // The label's task can run before the config is in place on some launches; poll briefly
        // rather than give up on the first look.
        Task { @MainActor in
            for _ in 0..<40 {
                if let host = model.hosts.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
                    let view = HostDetailView(hostID: host.id, initialTab: tab, initialRange: range).environment(model)
                    open(host.name, NSRect(x: 600, y: 100, width: 920, height: 820), NSHostingView(rootView: view))
                    return
                }
                try? await Task.sleep(for: .milliseconds(250))
            }
            NSLog("RackGlance debug: no host named %@ (have: %@)", name, model.hosts.map(\.name).joined(separator: ", "))
        }
    }

    private static func open(_ title: String, _ rect: NSRect, _ view: NSView) {
        let w = NSWindow(contentRect: rect, styleMask: [.titled, .closable, .resizable, .miniaturizable],
                         backing: .buffered, defer: false)
        w.title = title
        w.contentView = view
        // NSHostingView would otherwise shrink the window to the view's minimum size.
        w.setContentSize(rect.size)
        w.isReleasedWhenClosed = false
        w.makeKeyAndOrderFront(nil)
        // An LSUIElement app is never frontmost on its own, so windows would open behind others.
        NSApp.activate(ignoringOtherApps: true)
        windows.append(w)
    }
}
