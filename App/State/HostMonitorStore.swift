import AppKit
import ClearViewCore
import Foundation
import Observation
import WidgetKit

public enum SidebarSelectionMode: Equatable {
    case allNodes
    case group(String)
    case nodes(Set<UUID>)
}

@MainActor
@Observable
public final class HostMonitorStore {
    public var hosts: [HostConfig] = []
    public var snapshots: [UUID: HostSnapshot] = [:]
    public var histories: [UUID: NodeHistory] = [:]

    public var selection: SidebarSelectionMode = .allNodes
    #if DEBUG
    /// Demo mode (`DemoMode`): the tab a screen opens on.
    var demoNodeTab: NodeDetailTab?
    var demoOverviewTab: OverviewTopTab?
    #endif
    public var selectedHostIDs: Set<UUID> = []

    // Selectable polling controls
    public var isLiveMode: Bool = false {
        didSet { restartPollingLoop() }
    }
    /// Off also ends Live mode: refresh off means no automatic probes at all. Kept across launches, and read
    /// before the first poll, so a relaunch with refresh off sends nothing until Refresh.
    public var autoRefreshInterval: AutoRefreshInterval = {
        let raw = UserDefaults.standard.object(forKey: "clearview.autoRefreshInterval") as? Int
        return raw.flatMap(AutoRefreshInterval.init(rawValue:)) ?? .fifteenSeconds
    }() {
        didSet {
            UserDefaults.standard.set(autoRefreshInterval.rawValue, forKey: "clearview.autoRefreshInterval")
            if autoRefreshInterval == .off, isLiveMode { isLiveMode = false } // restarts the loop
            else { restartPollingLoop() }
        }
    }
    public var sshTimeoutSeconds: Double = 5.0 {
        didSet {
            Task { await poller.setTimeout(sshTimeoutSeconds) }
        }
    }
    public var collectDockerStatsDefault: Bool = true
    public var appearanceMode: AppearanceMode = {
        let raw = UserDefaults.standard.string(forKey: "clearview.appearanceMode") ?? ""
        return AppearanceMode(rawValue: raw) ?? .system
    }() {
        didSet {
            UserDefaults.standard.set(appearanceMode.rawValue, forKey: "clearview.appearanceMode")
            applyAppearance()
        }
    }

    public func applyAppearance() {
        let target: NSAppearance?
        switch appearanceMode {
        case .system: target = nil
        case .light: target = NSAppearance(named: .aqua)
        case .dark: target = NSAppearance(named: .darkAqua)
        }
        NSApp?.appearance = target
        for window in NSApp?.windows ?? [] {
            window.appearance = target
        }
    }
    public var lastPollDate: Date?
    public var isRefreshing: Bool = false

    /// AI-agent and MCP details for This Mac. On by default (docs/signin-privacy.md, "Privacy").
    public var thisMacAgents: Bool = UserDefaults.standard.object(forKey: "clearview.thisMacAgents") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(thisMacAgents, forKey: "clearview.thisMacAgents")
            agentSwitches.set(thisMacAgents, for: HostConfig.localhostID)
            if let index = hosts.firstIndex(where: \.isLocal) { hosts[index].collectAgents = thisMacAgents }
            fences.bump(HostConfig.localhostID)
            snapshots[HostConfig.localhostID]?.stripAgentData()
            Task { await poller.invalidateHost(id: HostConfig.localhostID) }
        }
    }

    // Sheets
    public var nodeSheet: NodeSheet?
    /// A key file waiting for its passphrase (asked once per session).
    public var pendingUnlock: String?
    /// Shown when hosts.json could not be loaded; saving is refused until it is fixed.
    public var storageProblem: String?
    /// Shown when the last write failed; cleared by the next successful one.
    public var saveProblem: String?

    private let configStore: HostConfigStore
    private let historyStore: HistoryRingStore
    private let widgetStore: WidgetSnapshotStore
    private let passphrases = PassphraseCache()
    private let publishesWidget: Bool
    /// A store that never connects (previews, the Debug demo): it does not poll, check key files, unlock keys or
    /// read ~/.ssh/config, however it is asked to.
    public let isOffline: Bool
    public let clearViewKey: ClearViewKeyStore
    private let poller: NodePoller
    /// The live agents setting, read by the poller when it builds each command.
    private let agentSwitches = AgentSwitches()
    private var declinedUnlocks: Set<String> = []
    private let networkWatcher = NetworkPathWatcher()

    private var pollingTask: Task<Void, Never>?
    private var lastWidgetReloadAt: Date = .distantPast
    private var lastStatuses: [UUID: HostStatus] = [:]
    /// The app's polls (timer, Refresh, network change) run one after another on this chain, so a Refresh is never
    /// skipped because a server is already being polled. Each poll gets a number; a host's result is applied only
    /// if no newer poll's result for it was applied already.
    private var pollChain: Task<Void, Never>?
    /// Polls queued or running on the chain.
    private var pollsPending = 0
    /// A Refresh is queued and has not started yet; another Refresh joins it.
    private var refreshPending = false
    /// A restarted loop (after adding or editing a server, or a new interval) wanted a poll while another was
    /// queued or running; it runs when the chain is empty instead of waiting for the next tick.
    private var pollWanted = false
    /// A poll is sending probes now (not just queued, and not one that returned because refresh is off).
    private var pollProbing = false
    /// A network reset is queued and has not started; later network changes join it.
    private var resetQueued = false
    /// The queued reset must poll again: a network change made a probing poll stale.
    private var resetRetries = false
    private var pollCounter = 0
    private var appliedPoll: [UUID: Int] = [:]
    /// Bumped synchronously on every change; work stamped before it is refused by the poller and the SSH pool.
    private let fences = ConnectionFences()

    /// Held for the app's lifetime: this is the one running copy allowed to poll and write.
    private let instanceLock: SingleInstanceLock?

    /// `startPolling: false` (previews and the Debug demo) keeps every file, the ClearView key included, in a
    /// throwaway folder, writes no widget snapshot and never connects: editing a preview or pressing Refresh in
    /// the demo cannot touch the real `hosts.json`, key or servers. The running app passes the instance lock.
    public init(startPolling: Bool = true, instanceLock: SingleInstanceLock? = nil, launchProblem: String? = nil) {
        self.instanceLock = instanceLock
        self.saveProblem = launchProblem
        let scratch = startPolling ? nil : FileManager.default.temporaryDirectory
            .appendingPathComponent("ClearView-preview-\(UUID().uuidString)", isDirectory: true)
        self.configStore = HostConfigStore(baseDirectory: scratch)
        self.historyStore = HistoryRingStore(baseDirectory: scratch)
        self.widgetStore = startPolling ? WidgetSnapshotStore() : WidgetSnapshotStore(directory: nil)
        self.publishesWidget = startPolling
        self.isOffline = !startPolling
        self.clearViewKey = ClearViewKeyStore(baseDirectory: scratch)
        let transport: SSHTransport = startPolling
            ? CitadelSSHConnectionPool(passphrases: passphrases, clearViewKey: clearViewKey, fences: fences)
            : OfflineTransport()
        self.poller = NodePoller(transport: transport, historyStore: historyStore, agents: agentSwitches, fences: fences)

        guard startPolling else { return }

        let remoteHosts = configStore.load().filter { !$0.isLocal }
        self.storageProblem = configStore.loadFailure?.localizedDescription
        self.hosts = [HostConfig.makeLocalhost(collectAgents: thisMacAgents)] + remoteHosts
        for host in hosts { agentSwitches.set(host.collectAgents, for: host.id) }

        if let first = hosts.first {
            self.selection = .nodes([first.id])
            self.selectedHostIDs = [first.id]
        } else {
            self.selection = .allNodes
        }

        Task {
            for host in hosts {
                let history = await historyStore.history(for: host.id)
                // The host may have been deleted, or a poll may have stored newer history, while this was read.
                guard hosts.contains(where: { $0.id == host.id }), histories[host.id] == nil else { continue }
                histories[host.id] = history
            }
        }

        networkWatcher.start { [weak self] in
            Task { @MainActor in
                self?.handleNetworkChange()
            }
        }

        restartPollingLoop()
    }

    // MARK: - Computed Groupings

    public var localhostConfig: HostConfig? {
        hosts.first(where: \.isLocal)
    }

    public var groupNames: [String] {
        let names = Set(hosts.filter { !$0.isLocal }.map(\.normalizedGroup))
        return names.sorted { a, b in
            if a == "Ungrouped" { return false }
            if b == "Ungrouped" { return true }
            return a.localizedCaseInsensitiveCompare(b) == .orderedAscending
        }
    }

    public func hosts(inGroup group: String) -> [HostConfig] {
        hosts
            .filter { !$0.isLocal && $0.normalizedGroup == group }
            .sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
    }

    public var onlineCount: Int {
        hosts.filter { snapshots[$0.id]?.status.isReachable == true }.count
    }

    public var hasAnyWarningOrError: Bool {
        hosts.contains { host in
            guard let status = snapshots[host.id]?.status else { return false }
            return status != .online && status != .connecting
        }
    }

    /// Resolves the currently active hosts for the detail pane.
    public var activeSelectedHosts: [HostConfig] {
        switch selection {
        case .allNodes:
            return hosts
        case .group(let name):
            return hosts(inGroup: name)
        case .nodes(let ids):
            return hosts.filter { ids.contains($0.id) }
        }
    }

    public var activeSelectionTitle: String {
        switch selection {
        case .allNodes:
            return "All Nodes"
        case .group(let name):
            return name
        case .nodes(let ids):
            if ids.count == 1, let host = hosts.first(where: { ids.contains($0.id) }) {
                return host.displayName
            }
            return "\(ids.count) Nodes Selected"
        }
    }

    // MARK: - Selection Helpers

    public func selectAllNodes() {
        selection = .allNodes
        selectedHostIDs = Set(hosts.map(\.id))
    }

    public func selectGroup(_ name: String) {
        selection = .group(name)
        selectedHostIDs = Set(hosts(inGroup: name).map(\.id))
    }

    public func selectNodes(_ ids: Set<UUID>) {
        if ids.isEmpty {
            selection = .allNodes
        } else {
            selection = .nodes(ids)
            selectedHostIDs = ids
        }
    }

    public func toggleNodeSelection(_ id: UUID, multiSelect: Bool) {
        if multiSelect {
            var next = selectedHostIDs
            if next.contains(id) {
                if next.count > 1 { next.remove(id) }
            } else {
                next.insert(id)
            }
            selectNodes(next)
        } else {
            selectNodes([id])
        }
    }

    // MARK: - Polling Control

    /// Polls every server now. While another poll is running, the refresh waits for it and then runs, so a server
    /// already being polled is still polled again afresh.
    public func refreshNow() {
        enqueuePoll(force: true)
    }

    /// Adds a poll to the chain. A timer poll is dropped while any poll is queued or running; a Refresh is dropped
    /// only while another Refresh is still waiting to start.
    private func enqueuePoll(force: Bool, wanted: Bool = false) {
        if force {
            guard !refreshPending else { return }
            refreshPending = true
        } else {
            guard pollsPending == 0 else {
                if wanted { pollWanted = true }
                return
            }
        }
        pollsPending += 1
        let previous = pollChain
        pollChain = Task { [weak self] in
            await previous?.value
            guard let self else { return }
            if force { refreshPending = false }
            await runPoll(force: force)
            pollFinished()
        }
    }

    /// Called when a job on the poll chain ends. Runs the poll a restarted loop wanted, once the chain is empty.
    private func pollFinished() {
        pollsPending -= 1
        if pollsPending == 0, pollWanted {
            pollWanted = false
            enqueuePoll(force: false)
        }
    }

    /// The fence stamp for a new draft test. Read it when the test starts, before any await, so a cancel that
    /// comes after stops the test.
    public func testStamp(_ testID: UUID) -> ConnectionFences.Stamp {
        fences.current(testID)
    }

    public func testConnection(host: HostConfig, testID: UUID, stamp: ConnectionFences.Stamp) async -> ConnectionTest {
        await poller.testConnection(host: host, testID: testID, stamp: stamp)
    }

    /// Stops a draft's connection test before its next step (the sheet closed or the draft changed).
    public func cancelTest(_ testID: UUID) {
        fences.bump(testID)
    }

    /// Seconds between automatic polls; nil when automatic refresh is off and only Refresh polls.
    private var cadence: TimeInterval? { isLiveMode ? 2.0 : autoRefreshInterval.timeInterval }

    /// Sessions over the old network are gone either way. The fence makes a poll sending probes now stale at once
    /// (a Refresh still waiting will connect afresh); the reset then runs on the poll chain, so no poll overlaps it,
    /// and polls again only with refresh on or for the poll it made stale.
    /// Several changes before the reset starts make one reset and at most one retry.
    private func handleNetworkChange() {
        resetRetries = resetRetries || pollProbing
        fences.bumpAll()
        guard !resetQueued else { return }
        resetQueued = true
        pollsPending += 1
        let previous = pollChain
        pollChain = Task { [weak self] in
            await previous?.value
            guard let self else { return }
            resetQueued = false
            let retry = resetRetries
            resetRetries = false
            await poller.resetBackoffAndDisconnectAll()
            if cadence != nil || retry { await runPoll(force: true) }
            pollFinished()
        }
    }

    private func restartPollingLoop() {
        pollingTask?.cancel()
        pollingTask = nil
        guard !hosts.isEmpty, let cadence else { return }

        pollingTask = Task { [weak self] in
            var first = true
            while !Task.isCancelled {
                // Holds the store only while queueing, not while sleeping, so a released store ends the loop.
                if let self { self.enqueuePoll(force: false, wanted: first) } else { return }
                first = false
                try? await Task.sleep(for: .seconds(cadence))
            }
        }
    }

    /// Runs only on the poll chain. An automatic poll whose refresh was switched off while it waited sends nothing.
    private func runPoll(force: Bool) async {
        guard !isOffline, !hosts.isEmpty, force || cadence != nil else { return }
        askForPassphraseIfNeeded()
        pollCounter += 1
        let pollNumber = pollCounter
        isRefreshing = true
        pollProbing = true
        defer {
            isRefreshing = false
            pollProbing = false
        }

        let currentHosts = hosts
        let capturedGenerations = Dictionary(uniqueKeysWithValues: currentHosts.map { ($0.id, fences.current($0.id)) })
        let updated = await poller.pollAll(hosts: currentHosts, stamps: capturedGenerations, force: force, liveMode: isLiveMode)
        var statusChanged = false

        for (id, snap) in updated {
            // Read history first, then check, with no suspension before applying: the host may have been deleted,
            // changed or polled again while either await ran.
            let history = await historyStore.history(for: id)
            guard hosts.contains(where: { $0.id == id }),
                  fences.current(id) == capturedGenerations[id],
                  pollNumber > appliedPoll[id, default: 0]
            else { continue }
            appliedPoll[id] = pollNumber
            if lastStatuses[id] != snap.status {
                statusChanged = true
                lastStatuses[id] = snap.status
            }
            snapshots[id] = snap
            histories[id] = history
        }
        lastPollDate = Date()
        publishWidget(reload: statusChanged)
    }

    /// Writes the widget snapshot from the app's current state (never from a poll batch), so a late poll cannot
    /// bring back a deleted host or an old name. Reloads the widget on change, otherwise at most every 15 min.
    private func publishWidget(reload: Bool) {
        guard publishesWidget else { return }
        widgetStore.write(WidgetSnapshot(hosts: hosts, snapshots: snapshots))
        let now = Date()
        if reload || now.timeIntervalSince(lastWidgetReloadAt) >= 15 * 60 {
            lastWidgetReloadAt = now
            WidgetCenter.shared.reloadTimelines(ofKind: "ClearViewWidget")
        }
    }

    // MARK: - Servers (persist first, then change what the UI shows)

    /// Saves an added, edited or duplicated server. `base` is the record the edit started from (nil when adding);
    /// `duplicating` is the server a new one was copied from. `observations` are the host keys the person just
    /// confirmed (at most one per hop). Throws, and changes nothing, if the write fails, the record changed since
    /// `base`, or a confirmation is stale.
    public func save(_ draft: HostConfig, editing base: HostConfig?, duplicating source: HostConfig? = nil,
                     confirming observations: [HostKeyObservation] = [], select: Bool = true) throws {
        guard !draft.isLocal else { return }
        let remote = hosts.filter { !$0.isLocal }
        // Flip the agents switch and fence the host first, so work already running sends nothing more.
        let wasOn = agentSwitches.isOn(draft.id)
        agentSwitches.set(draft.collectAgents, for: draft.id)
        fences.bump(draft.id)
        let saved: [HostConfig]
        do {
            saved = try configStore.commit(draft, editing: base, duplicating: source, confirming: observations, to: remote)
        } catch {
            agentSwitches.set(wasOn, for: draft.id)
            throw error
        }
        saveProblem = nil
        let isEdit = remote.contains { $0.id == draft.id }
        hosts = hosts.filter(\.isLocal) + saved
        if isEdit { snapshots.removeValue(forKey: draft.id) }
        let id = draft.id
        publishWidget(reload: true)
        if select { selectNodes([id]) }
        if isEdit {
            // Poll again only after the old session is gone, so the new poll's stamps are current.
            Task {
                await poller.invalidateHost(id: id)
                restartPollingLoop()
            }
        } else {
            restartPollingLoop()
        }
    }

    /// Switches AI-agent details for one server. Saved like any other edit.
    public func setAgents(_ on: Bool, for host: HostConfig) throws {
        if host.isLocal {
            thisMacAgents = on
            return
        }
        var draft = host
        draft.collectAgents = on
        try save(draft, editing: host, select: false)
    }

    /// Deletes a server. A failed write is shown in the window's banner and nothing changes.
    public func deleteHost(_ host: HostConfig) {
        guard !host.isLocal else { return }
        let remaining = hosts.filter { !$0.isLocal && $0.id != host.id }
        do {
            try configStore.save(remaining)
        } catch {
            saveProblem = "Could not delete \(host.displayName): \(error.localizedDescription)"
            return
        }
        saveProblem = nil
        fences.bump(host.id)
        hosts.removeAll { $0.id == host.id }
        snapshots.removeValue(forKey: host.id)
        histories.removeValue(forKey: host.id)
        appliedPoll.removeValue(forKey: host.id)
        lastStatuses.removeValue(forKey: host.id)
        selectedHostIDs.remove(host.id)
        agentSwitches.set(false, for: host.id)
        Task { await poller.removeHost(id: host.id) }
        publishWidget(reload: true)
        // The selection must not keep the deleted server, or a group that is now empty.
        switch selection {
        case .nodes(let ids) where ids.contains(host.id):
            selectNodes(ids.subtracting([host.id]))
        case .group(let name) where hosts(inGroup: name).isEmpty:
            selectNodes([])
        default:
            break
        }
        if selectedHostIDs.isEmpty, let first = hosts.first {
            selectNodes([first.id])
        }
    }

    // MARK: - Sign-in

    /// Key files the servers and their jump hosts use, for Settings → Sign-in and the passphrase questions.
    public var keyFilesInUse: [String] {
        Array(Set(hosts.flatMap(\.keyFilePaths))).sorted()
    }

    /// Asks once per session for the passphrase of each locked key file the servers use, one at a time.
    private func askForPassphraseIfNeeded() {
        guard !isOffline, pendingUnlock == nil else { return }
        let locked = keyFilesInUse.filter { !declinedUnlocks.contains($0) && SSHKeyFile.isLocked(path: $0) }
        Task {
            for path in locked where await passphrases.passphrase(for: path) == nil {
                if pendingUnlock == nil { pendingUnlock = path }
                return
            }
        }
    }

    /// Checks the passphrase against the file; remembers it for this session only if it works.
    public func unlock(path: String, passphrase: String) async throws {
        guard !isOffline else { pendingUnlock = nil; return }
        try await Self.checkPassphrase(path: path, passphrase: passphrase)
        await passphrases.remember(passphrase, for: path)
        pendingUnlock = nil
        // Poll with the unlocked key, unless refresh is off: then only ask for the next locked key, if any.
        if cadence != nil { refreshNow() } else { askForPassphraseIfNeeded() }
    }

    public func unlockForDraft(path: String, passphrase: String) async throws {
        guard !isOffline else { return }
        try await Self.checkPassphrase(path: path, passphrase: passphrase)
        await passphrases.remember(passphrase, for: path)
    }

    /// Unlocking a key can take a second (bcrypt), so it never runs on the main thread.
    private static func checkPassphrase(path: String, passphrase: String) async throws {
        _ = try await Task.detached { try SSHKeyFile.loadEd25519(path: path, passphrase: passphrase) }.value
    }

    public func declineUnlock() {
        if let pendingUnlock { declinedUnlocks.insert(pendingUnlock) }
        pendingUnlock = nil
    }

    public var clearViewPublicKey: String? {
        try? clearViewKey.publicKey()
    }

    /// Creates (or, on request, replaces) ClearView's own key and copies its public key. Replacing closes every session.
    @discardableResult
    public func createClearViewKey(replacing: Bool = false) throws -> String {
        let publicKey = try clearViewKey.create(replacing: replacing)
        copyToPasteboard(publicKey)
        if replacing {
            fences.bumpAll()
            Task { await poller.resetBackoffAndDisconnectAll() }
        }
        return publicKey
    }

    public func copyToPasteboard(_ text: String) {
        guard !isOffline else { return } // a preview or the demo leaves the person's clipboard alone
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

/// Which add/edit sheet is open.
public enum NodeSheet: Identifiable {
    case add
    case edit(HostConfig)
    case duplicate(of: HostConfig)

    public var id: String {
        switch self {
        case .add: return "add"
        case .edit(let host): return "edit-\(host.id)"
        case .duplicate(let host): return "duplicate-\(host.id)"
        }
    }
}

/// The transport of a store that never connects (previews, the Debug demo): every command fails at once, before
/// any key file or known_hosts is read.
private struct OfflineTransport: SSHTransport {
    func execute(command: String, on host: HostConfig, timeout: TimeInterval,
                 fence: ConnectionFences.Stamp?) async throws -> SSHProbeResult {
        throw SSHTransportError.connectionFailed("This copy shows example data and does not connect.")
    }
    func disconnect(hostID: UUID) async {}
    func disconnectAll() async {}
}
