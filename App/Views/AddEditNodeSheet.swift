import AppKit
import ClearViewCore
import SwiftUI

/// Add, edit or duplicate a server. Two steps: fill in and test; then (if the server is new to ClearView) confirm its
/// key, see what will be shown, and save. See docs/signin-privacy.md and the Paper page "Sign-in & Privacy".
struct AddEditNodeSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var store: HostMonitorStore
    let mode: NodeSheet

    private enum SignInChoice: Hashable { case sshSetup, clearViewKey }
    /// The jump host's key: the server's, a key file, or the ClearView key.
    private static let sameAsServer = "", clearViewKeyChoice = "clearview-key"
    private enum Field: Hashable { case address }

    @State private var displayName = ""
    @State private var groupName = ""
    @State private var hostname = ""
    @State private var portText = "22"
    @State private var username = NSUserName()
    @State private var signInChoice: SignInChoice = .sshSetup
    @State private var keyPath = ""
    @State private var collectDockerStats = true
    @State private var collectAgents = false
    @State private var useJump = false
    @State private var jumpHostname = ""
    @State private var jumpPortText = "22"
    @State private var jumpUsername = ""
    /// `sameAsServer`, `clearViewKeyChoice`, or a key file path.
    @State private var jumpKey = AddEditNodeSheet.sameAsServer
    /// Hosts from ~/.ssh/config as ssh resolves them; loaded off the main thread.
    @State private var sshConfigHosts: [ImportedSSHHost] = []

    @State private var isTesting = false
    @State private var test: ConnectionTest?
    /// The keys the person chose to trust (at most one per hop), while their fresh connection is being tried.
    @State private var candidates: [HostKeyRole: HostKeyObservation] = [:]
    /// The keys to save: set only after a fresh connection with all `candidates` succeeded.
    @State private var confirmed: [HostKeyObservation] = []
    @State private var passphrase = ""
    /// An unlock (bcrypt, up to a second) is running; the field and button wait for it.
    @State private var isUnlocking = false
    @State private var message: String?
    @State private var clearViewPublicKey: String?
    @AppStorage("clearview.localNetworkCardShown") private var localNetworkCardShown = false
    @FocusState private var focus: Field?

    private var existing: HostConfig? {
        if case .edit(let host) = mode { return host }
        return nil
    }

    private var original: HostConfig? {
        if case .duplicate(let host) = mode { return host }
        return nil
    }

    private var title: String {
        switch mode {
        case .add: return "Add server"
        case .edit: return "Edit server"
        case .duplicate: return "Duplicate server"
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    serverFields
                    signInSection
                    jumpSection
                    Toggle("Collect Docker container stats", isOn: $collectDockerStats)
                    Toggle("Show AI agent sessions on this server", isOn: $collectAgents)
                        .help("Names, counts and last-active times of coding-agent sessions, and MCP server names. Off until you switch it on.")
                    if agentsResetForNewDestination, !collectAgents {
                        Text("Switched off because this is a new address. Switch it on again if you want it here.")
                            .font(.system(size: 11)).foregroundStyle(ClearViewTheme.secondaryInk)
                    }
                    if showsLocalNetworkCard { localNetworkCard }
                    if case .signIn(.passphraseNeeded(let path)) = testError { passphraseCard(path: path) }
                    if let observation = test?.observation { confirmCard(observation) }
                    if let snap = test?.snapshot, snap.status.isReachable {
                        ConnectedSummary(host: buildConfig(), snapshot: snap)
                    } else if let snap = test?.snapshot, test?.observation == nil, testError.map(isPassphrase) != true {
                        Label(snap.errorMessage ?? "Could not connect", systemImage: "xmark.octagon")
                            .foregroundStyle(ClearViewTheme.statusRed)
                            .font(.system(size: 12, weight: .medium))
                    }
                    if !portsValid {
                        Text("A port must be a whole number from 1 to 65535.")
                            .font(.system(size: 11)).foregroundStyle(ClearViewTheme.statusRed)
                    }
                    if let message {
                        Text(message).font(.system(size: 11)).foregroundStyle(ClearViewTheme.statusRed)
                    }
                }
                .padding(20)
            }
            .frame(maxHeight: 540)
            Divider()
            footer
        }
        .frame(width: 500)
        .onAppear(perform: fill)
        // Closing the sheet stops a running test and makes every unlock still running for it irrelevant.
        .onDisappear {
            testRevision += 1
            cancelRunningTest()
        }
        .task {
            guard case .add = mode, !store.isOffline else { return } // a preview or the demo never runs ssh -G
            sshConfigHosts = await Task.detached { SSHConfigImporter.importHosts() }.value
        }
        .onChange(of: sameDestinationAsExisting) { wasSame, isSame in
            // Leaving the edited server's destination switches agents off once; switching it back on then sticks.
            if wasSame, !isSame, collectAgents {
                collectAgents = false
                agentsResetForNewDestination = true
            }
        }
        .onChange(of: connectionInputs) { _, _ in
            // Anything that changes who we connect to throws away the old test and confirmation,
            // and makes any test still running for the old draft irrelevant.
            testRevision += 1
            cancelRunningTest()
            isTesting = false
            test = nil
            candidates = [:]
            confirmed = []
            message = nil
        }
    }

    // MARK: - Sections

    private var header: some View {
        HStack {
            Text(title).font(.system(size: 16, weight: .semibold))
            Spacer()
            if case .add = mode, !sshConfigHosts.isEmpty {
                Menu("Fill from ~/.ssh/config") {
                    ForEach(sshConfigHosts) { entry in
                        Button(entry.alias) { prefill(from: entry) }
                    }
                }
                .fixedSize()
            }
        }
        .padding(18)
        .background(ClearViewTheme.sidebarBackground)
    }

    private var serverFields: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                labeled("Name") { TextField("web-01", text: $displayName) }
                labeled("Group") { TextField("Production", text: $groupName) }.frame(width: 160)
            }
            HStack(spacing: 12) {
                labeled("Address") {
                    TextField("192.0.2.10 or host.example.net", text: $hostname)
                        .font(.system(.body, design: .monospaced))
                        .focused($focus, equals: .address)
                }
                labeled("Port") { TextField("22", text: $portText).font(.system(.body, design: .monospaced)) }.frame(width: 70)
                labeled("User") { TextField("ops", text: $username).font(.system(.body, design: .monospaced)) }.frame(width: 110)
            }
            if let original, sameAddressAsOriginal {
                Text("Change the address: this is a copy of \(original.displayName).")
                    .font(.system(size: 11)).foregroundStyle(ClearViewTheme.statusAmber)
            }
        }
        .textFieldStyle(.roundedBorder)
    }

    private var signInSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Sign in with").font(.system(size: 11, weight: .semibold)).foregroundStyle(ClearViewTheme.secondaryInk)
            Picker("", selection: $signInChoice) {
                Text("My SSH setup").tag(SignInChoice.sshSetup)
                Text("ClearView key").tag(SignInChoice.clearViewKey)
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            switch signInChoice {
            case .sshSetup:
                HStack {
                    Picker("Key", selection: $keyPath) {
                        if keyPath.isEmpty { Text("Choose a key…").tag("") }
                        ForEach(keyChoices, id: \.self) { path in
                            Text(SSHPaths.abbreviate(path)).tag(path)
                        }
                    }
                    if !store.isOffline { Button("Other…", action: chooseKeyFile) }
                }
                Text("ClearView reads this file in place each time it connects. It never copies it or saves its passphrase.")
                    .font(.system(size: 11)).foregroundStyle(ClearViewTheme.secondaryInk)
            case .clearViewKey:
                if let clearViewPublicKey {
                    Text(clearViewPublicKey)
                        .font(.system(size: 10, design: .monospaced))
                        .lineLimit(2).truncationMode(.middle)
                        .textSelection(.enabled)
                    HStack {
                        Button("Copy public key") { store.copyToPasteboard(clearViewPublicKey) }
                        Text("Add it to ~/.ssh/authorized_keys on the server.")
                            .font(.system(size: 11)).foregroundStyle(ClearViewTheme.secondaryInk)
                    }
                } else {
                    HStack {
                        Button("Create ClearView key") {
                            do {
                                clearViewPublicKey = try store.createClearViewKey()
                            } catch {
                                message = error.localizedDescription
                            }
                        }
                        Text("Made in this Mac's Secure Enclave when it has one; it never leaves the Mac.")
                            .font(.system(size: 11)).foregroundStyle(ClearViewTheme.secondaryInk)
                    }
                }
            }
        }
    }

    /// Paper: "Add Node — Jump host fields (typed address)".
    private var jumpSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle("Connect through a jump host", isOn: $useJump)
            if useJump {
                HStack(spacing: 12) {
                    labeled("Jump host") {
                        TextField("bastion.example.net", text: $jumpHostname).font(.system(.body, design: .monospaced))
                    }
                    labeled("Port") { TextField("22", text: $jumpPortText).font(.system(.body, design: .monospaced)) }.frame(width: 70)
                    labeled("User") { TextField("ops", text: $jumpUsername).font(.system(.body, design: .monospaced)) }.frame(width: 110)
                }
                .textFieldStyle(.roundedBorder)
                labeled("Jump host key") {
                    Picker("", selection: $jumpKey) {
                        Text("Same as server").tag(Self.sameAsServer)
                        ForEach(keyChoices, id: \.self) { path in Text(SSHPaths.abbreviate(path)).tag(path) }
                        if clearViewPublicKey != nil { Text("ClearView key").tag(Self.clearViewKeyChoice) }
                    }
                    .labelsHidden()
                }
                Text("ClearView signs in to the jump host first, then reaches the server from there. Commands run only on the server.")
                    .font(.system(size: 11)).foregroundStyle(ClearViewTheme.secondaryInk)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var localNetworkCard: some View {
        notice(icon: "wifi", tint: ClearViewTheme.navyAccent,
               title: "macOS may ask to allow local network access",
               detail: "This address is on your local network. If macOS asks, choose Allow so ClearView can reach it.")
    }

    private func passphraseCard(path: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("\(SSHPaths.abbreviate(path)) is locked").font(.system(size: 12, weight: .semibold))
            Text("Asked once while ClearView is open. Never saved.").font(.system(size: 11)).foregroundStyle(ClearViewTheme.secondaryInk)
            HStack {
                SecureField("Passphrase", text: $passphrase).textFieldStyle(.roundedBorder).disabled(isUnlocking)
                Button("Unlock") {
                    // Retry only the connection this unlock was for. The fields are compared directly (they change
                    // before onChange bumps the revision); closing the sheet bumps the revision. Otherwise the person
                    // presses Connect again themselves.
                    let revision = testRevision, inputs = connectionInputs
                    let stillCurrent = { revision == testRevision && inputs == connectionInputs }
                    isUnlocking = true
                    Task {
                        defer { isUnlocking = false }
                        do {
                            try await store.unlockForDraft(path: path, passphrase: passphrase)
                            guard stillCurrent() else { return }
                            passphrase = ""
                            runTest()
                        } catch {
                            if stillCurrent() { message = error.localizedDescription }
                        }
                    }
                }
                .disabled(passphrase.isEmpty || isUnlocking)
            }
        }
        .padding(10)
        .background(ClearViewTheme.navySoft)
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private func confirmCard(_ observation: HostKeyObservation) -> some View {
        let isJump = observation.role == .jump
        let serverName = displayName.isEmpty ? hostname : displayName
        let name = isJump ? "the jump host \(observation.endpoint.host)" : (displayName.isEmpty ? observation.endpoint.host : displayName)
        let warning: String? = {
            if let replacing = observation.replacing {
                return "This server's key changed. ClearView expected \(replacing). Only trust the new key if you changed or rebuilt the server."
            }
            if !isJump, let original, original.confirmedFingerprint == observation.fingerprint {
                return "This server has the same key as \(original.displayName). It was probably cloned with its SSH host keys; regenerate them on this server."
            }
            return nil
        }()
        return VStack(alignment: .leading, spacing: 8) {
            Text(observation.replacing == nil ? "Is this \(name)?" : "\(isJump ? "The jump host" : name)'s key changed")
                .font(.system(size: 13, weight: .semibold))
            Text(isJump
                 ? "Step 1 of 2: ClearView has not seen this jump host before. Next it checks \(serverName)'s own key, through the jump host."
                 : "ClearView has not seen this server before. Check that the fingerprint matches what the server shows with `ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub`.")
                .font(.system(size: 11)).foregroundStyle(ClearViewTheme.secondaryInk)
                .fixedSize(horizontal: false, vertical: true)
            Text(observation.fingerprint)
                .font(.system(size: 11, design: .monospaced))
                .textSelection(.enabled)
            if let warning {
                Text(warning).font(.system(size: 11)).foregroundStyle(ClearViewTheme.statusAmber)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button(observation.replacing == nil ? "Trust and connect" : "Trust new key and connect") {
                candidates[observation.role] = observation
                runTest()
            }
            .disabled(isTesting)
        }
        .padding(12)
        .background(warning == nil ? ClearViewTheme.navySoft : ClearViewTheme.statusAmberSoft)
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private var footer: some View {
        HStack {
            Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
            Spacer()
            Button {
                localNetworkCardShown = localNetworkCardShown || LocalNetwork.looksLocal(firstHop)
                runTest()
            } label: {
                if isTesting { ProgressView().controlSize(.small) } else { Text(test == nil ? "Connect" : "Connect again") }
            }
            .disabled(!canTest || isTesting)

            Button(existing == nil ? "Add server" : "Save") { save() }
                .buttonStyle(.borderedProminent)
                .tint(ClearViewTheme.navyAccent)
                .keyboardShortcut(.defaultAction)
                .disabled(!canSave)
        }
        .padding(16)
        .background(ClearViewTheme.sidebarBackground)
    }

    // MARK: - Rules

    /// Everything that decides which server we talk to and how.
    private var connectionInputs: [String] {
        [hostname, portText, username, "\(signInChoice)", keyPath,
         "\(useJump)", jumpHostname, jumpPortText, jumpUsername, jumpKey]
    }

    private var testError: SSHTransportError? { test?.error }

    /// Editing, and the draft still reaches the server being edited (same address, port, user and jump host).
    private var sameDestinationAsExisting: Bool {
        existing.map { buildConfig().sameDestination(as: $0) } ?? false
    }

    /// An edit moved the server to a new destination, so its agent opt-in was switched off.
    @State private var agentsResetForNewDestination = false

    private func isPassphrase(_ error: SSHTransportError) -> Bool {
        if case .signIn(.passphraseNeeded) = error { return true }
        return false
    }

    private var sameAddressAsOriginal: Bool {
        guard let original, let port = HostEndpoint.port(from: portText) else { return false }
        return HostEndpoint(host: hostname, port: port) == original.endpoint
    }

    /// Both ports are whole numbers from 1 to 65535 (the jump host's only when there is one).
    private var portsValid: Bool {
        HostEndpoint.port(from: portText) != nil && (!useJump || HostEndpoint.port(from: jumpPortText) != nil)
    }

    /// What this Mac reaches: the jump host when there is one.
    private var firstHop: String { useJump && !jumpHostname.isEmpty ? jumpHostname : hostname }

    private var canTest: Bool {
        let draft = buildConfig() // names trimmed, as they are saved
        return !draft.hostname.isEmpty && !draft.username.isEmpty && portsValid && draft.signIn.isChosen
            && !sameAddressAsOriginal && (signInChoice == .sshSetup || clearViewPublicKey != nil)
            && (!useJump || (draft.jump.map { !$0.hostname.isEmpty && !$0.username.isEmpty } ?? false))
    }

    private var connected: Bool { test?.snapshot.status.isReachable == true }

    /// New and duplicated servers must connect first. An edit that keeps address, user and sign-in can save directly,
    /// unless a new key is being trusted: that needs its own successful connection first.
    private var canSave: Bool {
        guard !displayName.isEmpty, canTest, !isTesting else { return false }
        if !candidates.isEmpty, confirmed.count != candidates.count { return false }
        if let existing {
            let draft = buildConfig()
            let sameJump = draft.jump?.endpoint == existing.jump?.endpoint && draft.jump?.username == existing.jump?.username
                && draft.jump?.signIn == existing.jump?.signIn
            let sameConnection = draft.endpoint == existing.endpoint && draft.username == existing.username
                && draft.signIn == existing.signIn && sameJump
            return sameConnection || connected
        }
        return connected
    }

    private var showsLocalNetworkCard: Bool {
        !localNetworkCardShown && test == nil && LocalNetwork.looksLocal(firstHop)
    }

    private var keyChoices: [String] {
        var paths = store.isOffline ? [] : SSHPaths.keyFiles() // a preview or the demo lists no real keys
        if !keyPath.isEmpty, !paths.contains(keyPath) { paths.append(keyPath) }
        return paths
    }

    // MARK: - Actions

    private func fill() {
        clearViewPublicKey = store.clearViewPublicKey
        collectDockerStats = store.collectDockerStatsDefault
        guard let source = existing ?? original.map({ $0.duplicated() }) else {
            keyPath = store.isOffline ? "" : SSHPaths.keyFiles().first { $0.hasSuffix("id_ed25519") } ?? ""
            return
        }
        displayName = source.displayName
        groupName = source.group ?? ""
        hostname = source.hostname
        portText = String(source.port)
        username = source.username
        collectDockerStats = source.collectDockerStats
        collectAgents = source.collectAgents
        switch source.signIn {
        case .sshKeyFile(let path):
            signInChoice = .sshSetup
            keyPath = path
        case .clearViewKey:
            signInChoice = .clearViewKey
        }
        if let jump = source.jump {
            useJump = true
            jumpHostname = jump.hostname
            jumpPortText = String(jump.port)
            jumpUsername = jump.username
            switch jump.signIn {
            case nil: jumpKey = Self.sameAsServer
            case .sshKeyFile(let path): jumpKey = path
            case .clearViewKey: jumpKey = Self.clearViewKeyChoice
            }
        }
        if original != nil { focus = .address }
    }

    private func prefill(from entry: ImportedSSHHost) {
        displayName = entry.alias
        hostname = entry.hostname
        portText = String(entry.port)
        username = entry.username
        if let identity = entry.identityFile { keyPath = identity; signInChoice = .sshSetup }
        useJump = entry.jump != nil
        if let jump = entry.jump {
            jumpHostname = jump.hostname
            jumpPortText = String(jump.port)
            jumpUsername = jump.username
            jumpKey = jump.identityFile.map { $0 == entry.identityFile ? Self.sameAsServer : $0 } ?? Self.sameAsServer
        } else {
            jumpHostname = ""; jumpPortText = "22"; jumpUsername = ""; jumpKey = Self.sameAsServer
        }
    }

    private func chooseKeyFile() {
        guard !store.isOffline else { return } // a preview or the demo never browses ~/.ssh
        let panel = NSOpenPanel()
        panel.title = "Choose an SSH key (ClearView stores only its path)"
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true
        panel.directoryURL = SSHPaths.sshDirectory
        if panel.runModal() == .OK, let url = panel.url {
            keyPath = url.path
        }
    }

    private func buildConfig() -> HostConfig {
        var config = existing ?? HostConfig(displayName: "", hostname: "", username: "")
        config.displayName = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        config.group = groupName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : groupName.trimmingCharacters(in: .whitespacesAndNewlines)
        config.hostname = hostname.trimmingCharacters(in: .whitespacesAndNewlines)
        // An invalid port is kept invalid (0), never turned into 22: Test and Save stay off and saving refuses it.
        config.port = HostEndpoint.port(from: portText) ?? 0
        config.username = username.trimmingCharacters(in: .whitespacesAndNewlines)
        config.signIn = signInChoice == .clearViewKey ? .clearViewKey : .sshKeyFile(path: keyPath)
        config.collectDockerStats = collectDockerStats
        config.collectAgents = collectAgents
        if useJump {
            let signIn: SignInMethod? = switch jumpKey {
            case Self.sameAsServer: nil
            case Self.clearViewKeyChoice: .clearViewKey
            default: .sshKeyFile(path: jumpKey)
            }
            // Tested with the pin saving will keep (the same rule, in ClearViewCore); saving never takes it from here.
            var jump = JumpHost(hostname: jumpHostname, port: HostEndpoint.port(from: jumpPortText) ?? 0,
                                username: jumpUsername, signIn: signIn)
            jump.hostKeyPin = HostConfigStore.jumpPinBaseline(for: jump, editing: existing, duplicating: original)
            config.jump = jump
        } else {
            config.jump = nil
        }
        return config
    }

    @State private var testRevision = 0
    /// The fence of the connection test now running, cancelled when the draft changes or the sheet closes.
    @State private var runningTestID: UUID?

    private func cancelRunningTest() {
        if let runningTestID { store.cancelTest(runningTestID) }
        runningTestID = nil
    }

    private func runTest() {
        var draft = buildConfig()
        // Keys being tried, for the hops this draft still has at the same address; others are dropped.
        candidates = candidates.filter { $0.value.matches(draft) }
        let trying = Array(candidates.values)
        for observation in trying {
            let pin = HostKeyPin(endpoint: observation.endpoint, fingerprint: observation.fingerprint)
            switch observation.role {
            case .server: draft.hostKeyPin = pin
            case .jump: draft.jump?.hostKeyPin = pin
            }
        }
        testRevision += 1
        let revision = testRevision
        cancelRunningTest()
        let testID = UUID()
        let stamp = store.testStamp(testID) // now, so a field change before the task runs still cancels it
        runningTestID = testID
        isTesting = true
        message = nil
        Task {
            var result = await store.testConnection(host: draft, testID: testID, stamp: stamp)
            guard revision == testRevision else { return } // a result for an older draft
            if let seen = result.observation, trying.contains(where: { $0.role == seen.role }) {
                // The key changed again during the retry: offer it against the saved key, not the one being tried.
                let saved: String? = switch seen.role {
                // The baselines saving compares against: the saved pins, for the address they were confirmed for.
                case .server: buildConfig().confirmedFingerprint
                case .jump: buildConfig().jump?.confirmedFingerprint
                }
                let observation = HostKeyObservation(endpoint: seen.endpoint, fingerprint: seen.fingerprint, replacing: saved, role: seen.role)
                result = ConnectionTest(snapshot: result.snapshot, observation: observation, error: result.error)
                candidates[seen.role] = nil
            }
            isTesting = false
            test = result
            // Only keys that just connected successfully may be saved. A second hop's question keeps the first's key.
            confirmed = result.snapshot.status.isReachable && trying.count == candidates.count ? trying : []
            if !result.snapshot.status.isReachable, result.observation == nil { candidates = [:] }
        }
    }

    private func save() {
        do {
            try store.save(buildConfig(), editing: existing, duplicating: original, confirming: confirmed)
            dismiss()
        } catch {
            message = error.localizedDescription
        }
    }

    // MARK: - Small views

    private func labeled<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.system(size: 11, weight: .semibold)).foregroundStyle(ClearViewTheme.secondaryInk)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func notice(icon: String, tint: Color, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon).foregroundStyle(tint)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 12, weight: .semibold))
                Text(detail).font(.system(size: 11)).foregroundStyle(ClearViewTheme.secondaryInk)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(ClearViewTheme.navySoft)
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}

/// "Connected: what ClearView will show" — the inventory after a successful test.
private struct ConnectedSummary: View {
    let host: HostConfig
    let snapshot: HostSnapshot

    var body: some View {
        let inventory = NodeMetricInventory.build(host: host, snapshot: snapshot)
        VStack(alignment: .leading, spacing: 8) {
            Label("Connected · \(snapshot.osPrettyName ?? "server")\(snapshot.latencyMs.map { " · \($0) ms" } ?? "")",
                  systemImage: "checkmark.circle.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(ClearViewTheme.statusGreen)
            if !inventory.activeItems.isEmpty {
                section("WILL SHOW", color: ClearViewTheme.statusGreen, items: inventory.activeItems.map { "\($0.name) — \($0.detail)" })
            }
            if !inventory.needsAccessItems.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("NEEDS ACCESS").font(.system(size: 10, weight: .bold, design: .monospaced)).foregroundStyle(ClearViewTheme.statusAmber)
                    ForEach(inventory.needsAccessItems) { item in
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(item.name) — \(item.detail)").font(.system(size: 11, weight: .semibold))
                            Text(item.guidance ?? item.requirement).font(.system(size: 10)).foregroundStyle(ClearViewTheme.secondaryInk)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            if !inventory.skippedItems.isEmpty {
                section("NOT INSTALLED", color: ClearViewTheme.secondaryInk, items: [inventory.skippedItems.map(\.name).joined(separator: " · ")])
            }
        }
        .padding(12)
        .background(ClearViewTheme.controlSurface)
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(ClearViewTheme.hairline, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private func section(_ title: String, color: Color, items: [String]) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.system(size: 10, weight: .bold, design: .monospaced)).foregroundStyle(color)
            ForEach(items, id: \.self) { Text($0).font(.system(size: 11)).lineLimit(1) }
        }
    }
}

#if DEBUG
#Preview("Add server") {
    AddEditNodeSheet(store: PreviewFixtures.makeStore(), mode: .add)
}
#endif
