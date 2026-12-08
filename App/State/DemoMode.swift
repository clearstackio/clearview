#if DEBUG
import AppKit
import ClearViewCore
import SwiftUI

/// Debug builds only: shows one screen of the preview fixtures (example.net servers, no This Mac data) for README
/// screenshots and the launch video. The store never connects and keeps its files and key in a throwaway folder
/// (`HostMonitorStore(startPolling: false)`); the window takes no clicks; the instance lock, Sparkle and the menu
/// bar item are skipped. make.sh builds it with its own bundle id, so its settings are not the person's.
///
/// Only the demo build has it: `scripts/launch-media/make.sh` builds with the bundle id io.clearstack.clearview.demo,
/// so its settings, lock and windows are never the person's. That build always shows a scene (fleet by default),
/// even when opened from the Finder; an ordinary Debug or Release build never does.
///
///     build/launch/DerivedData/Build/Products/Debug/ClearView.app/Contents/MacOS/ClearView \
///         -ClearViewDemo node-agents -ClearViewDemoAppearance dark -clearview.appearanceMode Dark
///
/// The last pair sets the theme picker for this launch only (the argument domain).
enum DemoMode {
    enum Scene: String, CaseIterable {
        case fleet, containers, groupAgents = "group-agents", node, nodeHistory = "node-history",
             nodeAgents = "node-agents", menu
    }

    static let bundleID = "io.clearstack.clearview.demo"
    static let scene: Scene? = Bundle.main.bundleIdentifier == bundleID
        ? argument("-ClearViewDemo").flatMap(Scene.init(rawValue:)) ?? .fleet
        : nil
    private static let dark = argument("-ClearViewDemoAppearance") != "light"
    /// The window's size in points, so every capture lines up.
    static let windowSize = CGSize(width: 1280, height: 800)

    @MainActor
    static func makeStore(_ scene: Scene) -> HostMonitorStore {
        // From the first moment: no key press reaches the app (the window ignores clicks once it exists).
        keys = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .flagsChanged]) { _ in nil }
        let store = PreviewFixtures.makeStore()
        // A short history for the edge server too, so its sparkline is drawn instead of "Sampling…".
        let now = Date()
        let edge = PreviewFixtures.edgeHost.id
        let edgeCPU: [Double] = [41, 44, 52, 58, 49, 55, 61, 66, 59, 62, 70, 64, 57, 60, 63, 68, 61, 58, 62, 64]
        store.histories[edge] = NodeHistory(samples: edgeCPU.enumerated().map { index, cpu in
            HistorySample(timestamp: now.addingTimeInterval(Double(index - edgeCPU.count) * 60), status: .degraded,
                          cpuPercent: cpu, ioWaitPercent: cpu * 0.08, memPercent: 68 + Double(index % 5),
                          netBytesPerSec: 300 * 1024, diskBytesPerSec: 120 * 1024)
        }, events: [])
        switch scene {
        case .fleet, .menu: store.selectAllNodes()
        case .containers: store.selectAllNodes(); store.demoOverviewTab = .containers
        case .groupAgents: store.selectAllNodes(); store.demoOverviewTab = .agents
        case .node: store.demoNodeTab = .snapshot
        case .nodeHistory: store.demoNodeTab = .history
        case .nodeAgents: store.demoNodeTab = .agents
        }
        return store
    }

    /// Sets the appearance and puts the window at a fixed size, once it exists.
    @MainActor
    static func arrange() {
        let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        NSApp.appearance = appearance
        NSApp.windows.forEach { $0.ignoresMouseEvents = true } // clicks too, from the first frame
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            guard let window = NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain }) else { return }
            window.appearance = appearance
            if scene == .menu {
                // The menu bar panel on its own: as tall as its content, without window buttons.
                [.closeButton, .miniaturizeButton, .zoomButton].forEach { window.standardWindowButton($0)?.isHidden = true }
                window.setContentSize(CGSize(width: 320, height: 330)) // its list scrolls, so it has no natural height
                window.setFrameOrigin(NSPoint(x: 160, y: 160))
            } else {
                window.setFrame(NSRect(x: 160, y: 160, width: windowSize.width, height: windowSize.height), display: true)
            }
            window.makeFirstResponder(nil) // no focus ring in a screenshot
            window.ignoresMouseEvents = true // a screenshot, not a working copy: no clicks, no key presses
            // Stay frontmost while the window is open, so a capture never shows an inactive window. One timer per
            // launch; it stops when the window closes.
            guard keepFront == nil else { return }
            keepFront = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak window] _ in
                MainActor.assumeIsolated {
                    guard let window, window.isVisible else {
                        keepFront?.invalidate()
                        return
                    }
                    if !NSApp.isActive { NSApp.activate(ignoringOtherApps: true) }
                    if !window.isKeyWindow { window.makeKeyAndOrderFront(nil) }
                }
            }
        }
    }

    @MainActor private static var keepFront: Timer?
    @MainActor private static var keys: Any?

    private static func argument(_ name: String) -> String? {
        let args = ProcessInfo.processInfo.arguments
        guard let index = args.firstIndex(of: name), index + 1 < args.count else { return nil }
        return args[index + 1]
    }
}
#endif
