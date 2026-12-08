import ClearViewCore
import Sparkle
import SwiftUI

@main
struct ClearViewApp: App {
    @State private var store = HostMonitorStore()
    /// Sparkle checks the feed in Info.plist (SUFeedURL) and installs signed updates. See docs/decisions.md, "Updates".
    private let updater = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)

    var body: some Scene {
        Window("ClearView", id: "main") {
            MainContentView(store: store)
                .frame(minWidth: 780, minHeight: 520)
                .onAppear { store.applyAppearance() }
                .sheet(item: $store.nodeSheet) { mode in
                    AddEditNodeSheet(store: store, mode: mode)
                }
                .sheet(item: Binding(
                    get: { store.pendingUnlock.map(PendingUnlock.init) },
                    set: { if $0 == nil { store.declineUnlock() } }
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

        MenuBarExtra {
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
            SettingsView(store: store, updater: updater.updater)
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

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Unlock \(SSHPaths.abbreviate(path))").font(.system(size: 14, weight: .semibold))
            Text("Your servers use this key. ClearView asks once while it is open and never saves the passphrase.")
                .font(.system(size: 11)).foregroundStyle(ClearViewTheme.secondaryInk)
                .fixedSize(horizontal: false, vertical: true)
            SecureField("Passphrase", text: $passphrase).textFieldStyle(.roundedBorder)
            if let error { Text(error).font(.system(size: 11)).foregroundStyle(ClearViewTheme.statusRed) }
            HStack {
                Button("Not now") { store.declineUnlock(); dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Unlock") {
                    Task {
                        do {
                            try await store.unlock(path: path, passphrase: passphrase)
                            dismiss()
                        } catch let failure {
                            error = failure.localizedDescription
                        }
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(passphrase.isEmpty)
            }
        }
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
