import AppKit
import ClearViewCore
import ServiceManagement
import Sparkle
import SwiftUI

/// General · Sign-in · Privacy · About. No Keychain, no pairing. See docs/signin-privacy.md.
struct SettingsView: View {
    @Bindable var store: HostMonitorStore
    let updater: SPUUpdater
    @State private var statusMessage: String?
    @State private var openAtLogin = SMAppService.mainApp.status == .enabled
    @State private var showingCommands = false
    @State private var confirmingNewKey = false

    var body: some View {
        TabView {
            generalTab.tabItem { Label("General", systemImage: "gearshape") }
            signInTab.tabItem { Label("Sign-in", systemImage: "key") }
            privacyTab.tabItem { Label("Privacy", systemImage: "hand.raised") }
            aboutTab.tabItem { Label("About", systemImage: "info.circle") }
        }
        .padding(20)
        .frame(width: 560, height: 420)
    }

    private var generalTab: some View {
        Form {
            Picker("Appearance", selection: $store.appearanceMode) {
                ForEach(AppearanceMode.allCases) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            Picker("Refresh every", selection: $store.autoRefreshInterval) {
                ForEach(AutoRefreshInterval.allCases) { interval in
                    Text(interval.label).tag(interval)
                }
            }
            Stepper("SSH timeout: \(Int(store.sshTimeoutSeconds))s", value: $store.sshTimeoutSeconds, in: 2...15, step: 1)
            Toggle("Collect Docker container stats for new servers", isOn: $store.collectDockerStatsDefault)
            Toggle("Open at login", isOn: $openAtLogin)
                .onChange(of: openAtLogin) { _, on in
                    do {
                        if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                    } catch {
                        statusMessage = error.localizedDescription
                        openAtLogin = SMAppService.mainApp.status == .enabled
                    }
                }
            if let statusMessage {
                Text(statusMessage).font(.system(size: 11)).foregroundStyle(ClearViewTheme.statusRed)
            }
            UpdatesSection(updater: updater)
        }
        .formStyle(.grouped)
    }

    private var signInTab: some View {
        Form {
            Section("Your SSH keys") {
                if store.keyFilesInUse.isEmpty {
                    Text("No server uses a key from ~/.ssh yet.").foregroundStyle(ClearViewTheme.secondaryInk)
                }
                ForEach(store.keyFilesInUse, id: \.self) { path in
                    let count = store.hosts.filter { $0.keyFilePaths.contains(path) }.count
                    HStack {
                        Text(SSHPaths.abbreviate(path)).font(.system(size: 12, design: .monospaced))
                        Spacer()
                        Text("\(count) \(count == 1 ? "server" : "servers")").foregroundStyle(ClearViewTheme.secondaryInk)
                    }
                }
                Text("Read in place when ClearView connects. Never copied. Passphrases are asked once while ClearView is open and never saved.")
                    .font(.system(size: 11)).foregroundStyle(ClearViewTheme.secondaryInk)
            }
            Section("ClearView key") {
                if let key = store.clearViewPublicKey {
                    Text(key).font(.system(size: 10, design: .monospaced)).lineLimit(2).truncationMode(.middle).textSelection(.enabled)
                    HStack {
                        Button("Copy public key") {
                            store.copyToPasteboard(key)
                            statusMessage = "Public key copied. Add it to ~/.ssh/authorized_keys on your servers."
                        }
                        Spacer()
                        Button("Create new ClearView key…", role: .destructive) { confirmingNewKey = true }
                    }
                    Text(store.clearViewKey.existingKind == .secureEnclave
                         ? "Kept in this Mac's Secure Enclave. It cannot be copied off this Mac."
                         : "This Mac has no Secure Enclave, so the key is a file only ClearView can read.")
                        .font(.system(size: 11)).foregroundStyle(ClearViewTheme.secondaryInk)
                } else if store.clearViewKey.existingKind != nil {
                    // A saved key ClearView cannot use: say why, and offer to replace it.
                    Text(keyProblem)
                        .font(.system(size: 11)).foregroundStyle(ClearViewTheme.statusAmber)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Create new ClearView key…", role: .destructive) { confirmingNewKey = true }
                } else {
                    Button("Create ClearView key") { createKey(replacing: false) }
                    Text("A key made for ClearView, kept in this Mac's Secure Enclave when it has one.")
                        .font(.system(size: 11)).foregroundStyle(ClearViewTheme.secondaryInk)
                }
            }
            if let statusMessage {
                Text(statusMessage).font(.system(size: 11)).foregroundStyle(ClearViewTheme.navyAccent)
            }
        }
        .formStyle(.grouped)
        .confirmationDialog("Create a new ClearView key?", isPresented: $confirmingNewKey) {
            Button("Create new key", role: .destructive) { createKey(replacing: true) }
        } message: {
            Text("Servers that trust the current key will stop accepting ClearView until you add the new public key to them.")
        }
    }

    private var keyProblem: String {
        do {
            _ = try store.clearViewKey.load()
            return ""
        } catch {
            return error.localizedDescription
        }
    }

    private var privacyTab: some View {
        Form {
            Section {
                ForEach(store.hosts) { host in
                    Toggle(isOn: Binding(
                        get: { host.isLocal ? store.thisMacAgents : host.collectAgents },
                        set: { on in
                            do { try store.setAgents(on, for: host) } catch { statusMessage = error.localizedDescription }
                        }
                    )) {
                        Text(host.isLocal ? "This Mac" : host.displayName)
                    }
                }
            } header: {
                Text("Show AI agent sessions")
            } footer: {
                Text("When on, ClearView collects only session names, counts and last-active times, and MCP server names, transport and status. Never prompts, commands, URLs or file contents. Off for servers until you switch it on.")
                    .font(.system(size: 11)).foregroundStyle(ClearViewTheme.secondaryInk)
            }
            Button("Show commands…") { showingCommands = true }
            if let statusMessage {
                Text(statusMessage).font(.system(size: 11)).foregroundStyle(ClearViewTheme.statusRed)
            }
        }
        .formStyle(.grouped)
        .sheet(isPresented: $showingCommands) { CommandsSheet() }
    }

    private var aboutTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "gauge.with.dots.needle.33percent")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(ClearViewTheme.navyAccent)
                VStack(alignment: .leading, spacing: 2) {
                    Text("ClearView by ClearStack")
                        .font(.system(size: 15, weight: .bold))
                    Text("Version \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1.0") · Native macOS Host, VM, Docker & Agent Monitor")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(ClearViewTheme.secondaryInk)
                }
            }
            Divider()
            Text("Licensed under the GNU General Public License v3.0 or later (GPL-3.0-or-later) with Section 7(b) attribution preservation and Section 7(e) trademark terms. Copyright © 2026 ClearStack.")
                .font(.system(size: 11))
                .foregroundStyle(ClearViewTheme.secondaryInk)
                .fixedSize(horizontal: false, vertical: true)
            Text("This program comes with ABSOLUTELY NO WARRANTY. This is free software, and you are welcome to redistribute it under the conditions of the GPLv3 (see bundled LICENSE and NOTICE).")
                .font(.system(size: 10))
                .foregroundStyle(ClearViewTheme.secondaryInk)
                .fixedSize(horizontal: false, vertical: true)
            Link("Upstream Repository: github.com/clearstackio/clearview", destination: URL(string: "https://github.com/clearstackio/clearview")!)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(ClearViewTheme.navyAccent)
            Text("Open-source dependencies: Citadel 0.12.1 (MIT), Wellz26/swift-nio-ssh 0.3.8, SwiftNIO, Swift Crypto, Swift ASN.1, Swift Collections, Swift Atomics, Swift System, Swift Log (Apache-2.0), BigInt (MIT), and Sparkle 2.10.1 (MIT and others, for updates). Full LICENSE and NOTICE files are bundled in ClearView.app/Contents/Resources.")
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(ClearViewTheme.secondaryInk)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func createKey(replacing: Bool) {
        do {
            try store.createClearViewKey(replacing: replacing)
            statusMessage = "Public key copied. Add it to ~/.ssh/authorized_keys on your servers."
        } catch {
            statusMessage = error.localizedDescription
        }
    }
}

/// The exact read-only script ClearView sends to a Linux server, with AI-agent details on and off.
private struct CommandsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var agents = false

    var body: some View {
        let caps = HostCapabilities(hasSystemd: true, hasDocker: true, hasPortProbe: true, agentHarnesses: AgentHarness.allCases)
        VStack(alignment: .leading, spacing: 10) {
            Text("Sample: what ClearView sends to a Linux server with systemd and Docker. The real script depends on what each server has.")
                .font(.system(size: 11)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Toggle("With AI agent sessions on", isOn: $agents)
            ScrollView {
                Text(EcosystemTelemetry.discoverCapabilitiesCommand(includeAgents: agents) + "\n\n"
                     + TelemetryCommand.probe(includeDockerStats: true, includeAgents: agents, capabilities: caps))
                    .font(.system(size: 10, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(width: 620, height: 480)
    }
}

#if DEBUG
#Preview("Settings Window") {
    SettingsView(store: PreviewFixtures.makeStore(),
                 updater: SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: nil, userDriverDelegate: nil).updater)
}
#endif

/// Sparkle's two settings, set only when the person changes them (they live in Sparkle's own defaults).
private struct UpdatesSection: View {
    let updater: SPUUpdater
    @State private var checks: Bool
    @State private var installs: Bool

    init(updater: SPUUpdater) {
        self.updater = updater
        _checks = State(initialValue: updater.automaticallyChecksForUpdates)
        _installs = State(initialValue: updater.automaticallyDownloadsUpdates)
    }

    private var version: String {
        let info = Bundle.main.infoDictionary
        return "Version \(info?["CFBundleShortVersionString"] as? String ?? "?") (\(info?["CFBundleVersion"] as? String ?? "?"))"
    }

    var body: some View {
        Section("Updates") {
            Toggle(isOn: $checks) {
                Text("Check for updates automatically")
                Text("Once a day, from GitHub Pages. The request carries the app and Sparkle versions.")
            }
            .onChange(of: checks) { _, on in updater.automaticallyChecksForUpdates = on }
            Toggle("Download and install updates automatically", isOn: $installs)
                .disabled(!checks)
                .onChange(of: installs) { _, on in updater.automaticallyDownloadsUpdates = on }
            HStack {
                Text(version).font(.system(size: 11, design: .monospaced)).foregroundStyle(ClearViewTheme.secondaryInk)
                Spacer()
                CheckForUpdatesButton(updater: updater, title: "Check Now")
            }
        }
    }
}
