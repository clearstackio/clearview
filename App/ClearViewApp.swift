import AppKit
import ClearViewCore
import Sparkle
import SwiftUI

@main
struct ClearViewApp: App {
    @State private var store: HostMonitorStore
    /// Sparkle checks the feed in Info.plist (SUFeedURL) and installs signed updates. See docs/decisions.md, "Updates".
    private let updater: SPUStandardUpdaterController

    /// One running copy per user (docs/decisions.md). A second copy shows the running one and quits before it
    /// reads or writes anything, Sparkle included. If the lock cannot be taken at all, the app runs and says so.
    init() {
        #if DEBUG
        if let scene = DemoMode.scene {
            _store = State(initialValue: DemoMode.makeStore(scene))
            updater = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: nil, userDriverDelegate: nil)
            return
        }
        #endif
        var lock: SingleInstanceLock?
        var problem: String?
        switch SingleInstanceLock.acquire() {
        case .acquired(let acquired):
            lock = acquired
        case .heldByAnotherCopy:
            let me = ProcessInfo.processInfo.processIdentifier
            if let running = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
                .first(where: { $0.processIdentifier != me }) {
                running.activate()
            } else {
                // Another build of ClearView holds the lock: say so instead of quitting silently.
                let alert = NSAlert()
                alert.messageText = "ClearView is already running"
                alert.informativeText = "Another copy of ClearView is open. Quit it first, then open this one."
                alert.runModal()
            }
            exit(0)
        case .unavailable(let reason):
            problem = "ClearView could not check whether another copy is running (\(reason)). Run only one copy."
        }
        _store = State(initialValue: HostMonitorStore(instanceLock: lock, launchProblem: problem))
        updater = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
    }

    /// False only in the demo build (DemoMode): no menu bar item and no Settings.
    private var showsMenuBarItem: Bool {
        #if DEBUG
        DemoMode.scene == nil
        #else
        true
        #endif
    }

    @ViewBuilder private var mainContent: some View {
        #if DEBUG
        if DemoMode.scene == .menu {
            MenuBarPopoverView(store: store)
        } else {
            MainContentView(store: store).frame(minWidth: 780, minHeight: 520)
        }
        #else
        MainContentView(store: store).frame(minWidth: 780, minHeight: 520)
        #endif
    }

    var body: some Scene {
        Window("ClearView", id: "main") {
            mainContent
                .onAppear {
                    store.applyAppearance()
                    #if DEBUG
                    if DemoMode.scene != nil { DemoMode.arrange() }
                    #endif
                }
                .sheet(item: $store.nodeSheet) { mode in
                    AddEditNodeSheet(store: store, mode: mode)
                }
                // Not now declines explicitly; dismissing after a successful unlock must not decline the next key,
                // which may already be pending by the time SwiftUI clears the binding.
                .sheet(item: Binding(
                    get: { store.pendingUnlock.map(PendingUnlock.init) },
                    set: { _ in }
                )) { pending in
                    UnlockKeySheet(store: store, path: pending.path)
                }
        }
        .defaultSize(width: 960, height: 760)
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(after: .appInfo) {
                CheckForUpdatesButton(updater: updater.updater)
            }
        }

        MenuBarExtra(isInserted: .constant(showsMenuBarItem)) {
            MenuBarPopoverView(store: store)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: store.hasAnyWarningOrError ? "exclamationmark.triangle.fill" : "gauge.with.dots.needle.33percent")
                Text("\(store.onlineCount)/\(store.hosts.count)")
                    .monospacedDigit()
            }
        }
        .menuBarExtraStyle(.window)

        Settings {
            // The demo has no settings: nothing in it may change the Mac (Open at login, the ClearView key).
            if showsMenuBarItem { SettingsView(store: store, updater: updater.updater) }
        }
    }
}

/// "Check for Updates…", enabled while Sparkle can check (Sparkle's SwiftUI recipe).
struct CheckForUpdatesButton: View {
    @ObservedObject private var model: CanCheckForUpdates
    private let updater: SPUUpdater

    init(updater: SPUUpdater, title: String = "Check for Updates…") {
        self.updater = updater
        self.title = title
        model = CanCheckForUpdates(updater: updater)
    }

    private let title: String

    var body: some View {
        Button(title) { updater.checkForUpdates() }
            .disabled(!model.canCheckForUpdates)
    }
}

@MainActor
final class CanCheckForUpdates: ObservableObject {
    @Published var canCheckForUpdates = false

    init(updater: SPUUpdater) {
        updater.publisher(for: \.canCheckForUpdates).assign(to: &$canCheckForUpdates)
    }
}

private struct PendingUnlock: Identifiable {
    let path: String
    var id: String { path }
}

/// Asks for a key file's passphrase once per session. Kept in memory only.
private struct UnlockKeySheet: View {
    @Environment(\.dismiss) private var dismiss
    let store: HostMonitorStore
    let path: String
    @State private var passphrase = ""
    @State private var error: String?
    /// An unlock (bcrypt, up to a second) is running: every control waits, so one attempt cannot outlive the sheet.
    @State private var isUnlocking = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Unlock \(SSHPaths.abbreviate(path))").font(.system(size: 14, weight: .semibold))
            Text("Your servers use this key. ClearView asks once while it is open and never saves the passphrase.")
                .font(.system(size: 11)).foregroundStyle(ClearViewTheme.secondaryInk)
                .fixedSize(horizontal: false, vertical: true)
            SecureField("Passphrase", text: $passphrase).textFieldStyle(.roundedBorder).disabled(isUnlocking)
            if let error { Text(error).font(.system(size: 11)).foregroundStyle(ClearViewTheme.statusRed) }
            HStack {
                Button("Not now") { store.declineUnlock(); dismiss() }.keyboardShortcut(.cancelAction)
                    .disabled(isUnlocking)
                Spacer()
                Button("Unlock") {
                    isUnlocking = true
                    Task {
                        defer { isUnlocking = false }
                        do {
                            try await store.unlock(path: path, passphrase: passphrase)
                            dismiss()
                        } catch let failure {
                            error = failure.localizedDescription
                        }
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(passphrase.isEmpty || isUnlocking)
            }
        }
        .interactiveDismissDisabled(isUnlocking)
        .padding(18)
        .frame(width: 400)
    }
}

struct MainContentView: View {
    @Bindable var store: HostMonitorStore

    var body: some View {
        VStack(spacing: 0) {
            if let problem = store.storageProblem ?? store.saveProblem {
                Label(problem, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(ClearViewTheme.statusAmber)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                    .background(ClearViewTheme.statusAmberSoft)
            }
            splitView
        }
    }

    private var splitView: some View {
        NavigationSplitView {
            SidebarView(store: store)
                .navigationSplitViewColumnWidth(min: 210, ideal: 236, max: 280)
        } detail: {
            let active = store.activeSelectedHosts
            if case .nodes(let ids) = store.selection, ids.count == 1, let single = active.first {
                NodeDetailView(store: store, host: single)
            } else {
                GroupOverviewView(store: store, title: store.activeSelectionTitle, hosts: active)
            }
        }
    }
}

#if DEBUG
#Preview("Main Window — Node Detail") {
    MainContentView(store: PreviewFixtures.makeStore())
        .frame(width: 960, height: 780)
}

#Preview("Main Window — Production Group") {
    MainContentView(store: PreviewFixtures.makeStore(selectGroup: "Production"))
        .frame(width: 960, height: 720)
}

#Preview("Main Window — Dark Mode") {
    MainContentView(store: PreviewFixtures.makeStore())
        .frame(width: 960, height: 780)
        .preferredColorScheme(.dark)
}
#endif
