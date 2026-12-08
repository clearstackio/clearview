import Foundation
import Network

/// The result of testing a draft server in the add/edit sheet.
public struct ConnectionTest: Sendable {
    public let snapshot: HostSnapshot
    /// Set when the server's key is not trusted yet; the person may confirm it.
    public let observation: HostKeyObservation?
    public let error: SSHTransportError?

    public init(snapshot: HostSnapshot, observation: HostKeyObservation? = nil, error: SSHTransportError? = nil) {
        self.snapshot = snapshot
        self.observation = observation
        self.error = error
    }
}

/// The live "show AI agent sessions" setting per host. The app flips it synchronously; the poller and the This Mac
/// collector read it at the moment they build each command or read each file.
public final class AgentSwitches: @unchecked Sendable {
    private let lock = NSLock()
    private var on: Set<UUID> = []

    public init() {}

    public func set(_ value: Bool, for id: UUID) {
        lock.withLock { if value { on.insert(id) } else { on.remove(id) } }
    }

    public func isOn(_ id: UUID) -> Bool { lock.withLock { on.contains(id) } }
}

/// Coordinates concurrent host polling with:
/// - Single-flight protection per node (no overlapping polls)
/// - Smart Docker stats cadence (keeps 2s `Live` mode fast while refreshing container stats every ~10s)
/// - Exponential backoff on failing hosts (`5s -> 15s -> 30s -> 60s`)
/// - Overlay-aware error classification (Tailscale / Defined VPN unreachable vs Host Down)
/// - AI-agent details only for hosts where they are switched on, checked when each command is built
public actor NodePoller {
    private let transport: SSHTransport
    private let historyStore: HistoryRingStore

    private var lastSnapshots: [UUID: HostSnapshot] = [:]
    private var detectedOS: [UUID: RemoteOS] = [:]
    private var learnedCapabilities: [UUID: HostCapabilities] = [:]
    private let fences: ConnectionFences
    private var deletedHostIDs: Set<UUID> = []
    /// Hosts being polled, with the stamp each poll runs under. A poll under an older stamp does not block a new one.
    private var inFlight: [UUID: ConnectionFences.Stamp] = [:]
    private var lastDockerStatsAt: [UUID: Date] = [:]
    private var consecutiveFailures: [UUID: Int] = [:]
    private var nextAllowedPollAt: [UUID: Date] = [:]
    private let agents: AgentSwitches

    public var sshTimeout: TimeInterval = 5.0
    public var dockerStatsMinInterval: TimeInterval = 10.0

    public init(transport: SSHTransport, historyStore: HistoryRingStore, agents: AgentSwitches = AgentSwitches(),
                fences: ConnectionFences = ConnectionFences()) {
        self.fences = fences
        self.transport = transport
        self.historyStore = historyStore
        self.agents = agents
    }

    public func setTimeout(_ seconds: TimeInterval) {
        sshTimeout = max(2.0, seconds)
    }

    nonisolated func includesAgents(_ host: HostConfig) -> Bool {
        host.collectAgents && agents.isOn(host.id)
    }

    public func resetBackoffAndDisconnectAll() async {
        consecutiveFailures.removeAll()
        nextAllowedPollAt.removeAll()
        detectedOS.removeAll()
        learnedCapabilities.removeAll()
        await transport.disconnectAll()
    }

    public func invalidateHost(id: UUID) async {
        forget(id)
        deletedHostIDs.remove(id)
        await transport.disconnect(hostID: id)
    }

    public func removeHost(id: UUID) async {
        forget(id)
        deletedHostIDs.insert(id)
        await transport.disconnect(hostID: id)
    }

    private func forget(_ id: UUID) {
        fences.bump(id)
        lastSnapshots.removeValue(forKey: id)
        detectedOS.removeValue(forKey: id)
        learnedCapabilities.removeValue(forKey: id)
        lastDockerStatsAt.removeValue(forKey: id)
        consecutiveFailures.removeValue(forKey: id)
        nextAllowedPollAt.removeValue(forKey: id)
    }

    /// Tests a draft server under a throwaway id, so testing never touches a live pooled session.
    /// A test never collects AI-agent details.
    /// Tests a draft. `testID` names this test's fence: bumping it (`ConnectionFences.bump(testID)`) when the draft
    /// changes or its window closes stops the test before its next step, so an abandoned test sends nothing more.
    /// `stamp` is the fence the caller read when it started the test, before any await, so a cancel that comes
    /// before this actor runs still counts; nil reads it now.
    public func testConnection(host: HostConfig, testID: UUID = UUID(), stamp: ConnectionFences.Stamp? = nil) async -> ConnectionTest {
        let draft = HostConfig(
            id: testID, displayName: host.displayName, group: host.group, hostname: host.hostname, port: host.port,
            username: host.username, signIn: host.signIn, hostKeyPin: host.hostKeyPin,
            collectDockerStats: host.collectDockerStats, collectAgents: false, thresholds: host.thresholds,
            jump: host.jump
        )
        let test: ConnectionTest
        do {
            let snap = try await probe(draft, displayAs: host, generation: stamp ?? fences.current(testID), includeAgents: false, previous: nil,
                                       cachedOS: nil, cachedCaps: nil, dockerStats: draft.collectDockerStats).snapshot
            test = ConnectionTest(snapshot: snap)
        } catch SSHTransportError.superseded {
            // The draft changed (its result is discarded) or the network changed while it was being tested.
            test = ConnectionTest(snapshot: .errorSnapshot(hostID: host.id, status: .offline,
                                                           message: "The test was interrupted. Test again."),
                                  error: .superseded)
        } catch SSHTransportError.hostKeyNotTrusted(let observation) {
            let error = SSHTransportError.hostKeyNotTrusted(observation)
            test = ConnectionTest(snapshot: Self.errorSnapshot(error, for: host), observation: observation, error: error)
        } catch {
            test = ConnectionTest(snapshot: Self.errorSnapshot(error, for: host), error: error as? SSHTransportError)
        }
        await transport.disconnect(hostID: draft.id)
        return test
    }

    private struct ProbeOutcome: Sendable {
        let os: RemoteOS
        let caps: HostCapabilities?
        let snapshot: HostSnapshot
    }

    /// One poll of one remote host: detect OS, discover capabilities, run the probe. All within one deadline.
    private func probe(
        _ host: HostConfig,
        displayAs: HostConfig,
        generation: ConnectionFences.Stamp?,
        includeAgents: @autoclosure () -> Bool,
        previous: HostSnapshot?,
        cachedOS: RemoteOS?,
        cachedCaps: HostCapabilities?,
        dockerStats: Bool
    ) async throws -> ProbeOutcome {
        guard host.signIn.isChosen else { throw SSHTransportError.signIn(.notChosen) }
        let deadline = ContinuousClock.now.advanced(by: .seconds(sshTimeout))
        /// Checked before every command: a poll that started before a change sends nothing more after it.
        func remaining() throws -> TimeInterval {
            if let generation, fences.current(host.id) != generation { throw SSHTransportError.superseded }
            let d = ContinuousClock.now.duration(to: deadline)
            let secs = Double(d.components.seconds) + Double(d.components.attoseconds) / 1e18
            guard secs > 0.1 else { throw SSHTransportError.timeout }
            return secs
        }

        let os: RemoteOS
        if let cachedOS {
            os = cachedOS
        } else {
            os = MetricsAdapterRegistry.parseOS(try await transport.execute(command: MetricsAdapterRegistry.detectCommand, on: host, timeout: try remaining(), fence: generation).output)
        }

        let caps: HostCapabilities?
        if let cachedCaps {
            caps = cachedCaps
        } else if os == .linux || os == .macOS {
            let command = EcosystemTelemetry.discoverCapabilitiesCommand(includeAgents: includeAgents())
            caps = (try? await transport.execute(command: command, on: host, timeout: try remaining(), fence: generation))
                .map { EcosystemTelemetry.parseCapabilities($0.output) }
        } else {
            caps = nil
        }

        let agents = includeAgents()
        let adapter = MetricsAdapterRegistry.adapter(for: os)
        let command = adapter.probeCommand(includeDockerStats: dockerStats, includeAgents: agents, capabilities: caps)
        let result = try await transport.execute(command: command, on: host, timeout: try remaining(), fence: generation)
        var snap = try adapter.parse(
            rawOutput: result.output, host: displayAs, latencyMs: result.latencyMs,
            previous: previous, capabilities: caps, collectedAt: Date()
        )
        if !agents { snap.stripAgentData() }
        return ProbeOutcome(os: os, caps: caps, snapshot: snap)
    }

    /// Polls a batch of hosts concurrently. Never trusts a new host key: unconfirmed servers report that instead.
    /// `stamps`: the fence stamps the caller took together with `hosts`, so a config copied before a change can
    /// never be sent under a newer stamp. Missing stamps are taken now.
    public func pollAll(
        hosts: [HostConfig],
        stamps: [UUID: ConnectionFences.Stamp] = [:],
        force: Bool = false,
        liveMode: Bool = false
    ) async -> [UUID: HostSnapshot] {
        let now = Date()
        var results: [UUID: HostSnapshot] = [:]

        await withTaskGroup(of: (UUID, ConnectionFences.Stamp, RemoteOS?, HostCapabilities?, HostSnapshot?).self) { group in
            for host in hosts {
                deletedHostIDs.remove(host.id)
                if !force, let nextAllowed = nextAllowedPollAt[host.id], now < nextAllowed { continue }
                let gen = stamps[host.id] ?? fences.current(host.id)
                if inFlight[host.id] == gen { continue }
                inFlight[host.id] = gen

                // Manual refresh re-learns OS and capabilities.
                if force {
                    detectedOS.removeValue(forKey: host.id)
                    learnedCapabilities.removeValue(forKey: host.id)
                }

                let dockerStats: Bool = {
                    guard host.collectDockerStats else { return false }
                    if force || !liveMode { return true }
                    guard let last = lastDockerStatsAt[host.id] else { return true }
                    return now.timeIntervalSince(last) >= dockerStatsMinInterval
                }()

                let previous = lastSnapshots[host.id]
                let cachedOS = detectedOS[host.id]
                let cachedCaps = learnedCapabilities[host.id]

                group.addTask {
                    if host.isLocal {
                        let agents: @Sendable () -> Bool = { self.includesAgents(host) }
                        let caps = cachedCaps ?? LocalMacMetricsCollector.discoverCapabilities(includeAgents: agents)
                        let snap = LocalMacMetricsCollector.collect(host: host, previous: previous, capabilities: caps, includeAgents: agents)
                        return (host.id, gen, .macOS, caps, snap)
                    }
                    do {
                        let outcome = try await self.probeWithLiveSetting(host, generation: gen, previous: previous, cachedOS: cachedOS, cachedCaps: cachedCaps, dockerStats: dockerStats)
                        return (host.id, gen, outcome.os, outcome.caps, outcome.snapshot)
                    } catch is CancellationError {
                        return (host.id, gen, cachedOS, cachedCaps, nil)
                    } catch SSHTransportError.superseded {
                        return (host.id, gen, cachedOS, cachedCaps, nil)
                    } catch {
                        return (host.id, gen, cachedOS, cachedCaps, Self.errorSnapshot(error, for: host))
                    }
                }
            }

            for await (hostID, gen, resolvedOS, resolvedCaps, maybeSnap) in group {
                if inFlight[hostID] == gen { inFlight.removeValue(forKey: hostID) }
                // Drop results for hosts deleted or changed while the poll was in flight.
                guard !deletedHostIDs.contains(hostID), fences.current(hostID) == gen else { continue }
                if let resolvedOS { detectedOS[hostID] = resolvedOS }
                if let resolvedCaps { learnedCapabilities[hostID] = resolvedCaps }
                guard let snap = maybeSnap else { continue }
                let prev = lastSnapshots[hostID]
                lastSnapshots[hostID] = snap
                results[hostID] = snap

                if snap.status.isReachable {
                    consecutiveFailures[hostID] = 0
                    nextAllowedPollAt.removeValue(forKey: hostID)
                    if snap.collectedFreshDockerStats { lastDockerStatsAt[hostID] = snap.collectedAt }
                } else {
                    let count = (consecutiveFailures[hostID] ?? 0) + 1
                    consecutiveFailures[hostID] = count
                    let backoff: TimeInterval = [5, 15, 30, 60][min(count, 4) - 1]
                    nextAllowedPollAt[hostID] = snap.collectedAt.addingTimeInterval(backoff)
                }
                await historyStore.record(snapshot: snap, previous: prev)
            }
        }
        return results
    }

    /// Runs `probe` on the actor so the agents setting is read when each command is built.
    private func probeWithLiveSetting(
        _ host: HostConfig, generation: ConnectionFences.Stamp, previous: HostSnapshot?, cachedOS: RemoteOS?, cachedCaps: HostCapabilities?, dockerStats: Bool
    ) async throws -> ProbeOutcome {
        try await probe(host, displayAs: host, generation: generation, includeAgents: self.includesAgents(host), previous: previous,
                        cachedOS: cachedOS, cachedCaps: cachedCaps, dockerStats: dockerStats)
    }

    static func errorSnapshot(_ error: Error, for host: HostConfig) -> HostSnapshot {
        guard let sshErr = error as? SSHTransportError else {
            return .errorSnapshot(hostID: host.id, status: .offline, message: error.localizedDescription)
        }
        switch sshErr {
        case .authenticationFailed, .hostKeyNotTrusted, .hostKeyRefused, .signIn:
            return .errorSnapshot(hostID: host.id, status: .authError, message: sshErr.localizedDescription)
        case .timeout:
            let overlay = host.overlayKind != .standard
            return .errorSnapshot(
                hostID: host.id,
                status: overlay ? .overlayUnreachable : .offline,
                message: overlay ? "Timed out reaching overlay host — check Tailscale / Defined VPN" : "Connection timed out"
            )
        case .connectionFailed(let detail):
            let isRouteOrDNS = ["no route", "unreachable", "nodename", "resolve"].contains { detail.localizedCaseInsensitiveContains($0) }
            if host.overlayKind != .standard && isRouteOrDNS {
                return .errorSnapshot(hostID: host.id, status: .overlayUnreachable, message: "Overlay route unavailable — check Tailscale / Defined VPN")
            }
            return .errorSnapshot(hostID: host.id, status: .offline, message: detail)
        case .superseded:
            return .errorSnapshot(hostID: host.id, status: .connecting, message: sshErr.localizedDescription)
        }
    }
}

// MARK: - Debounced NWPathMonitor Trigger (VPN / Network Changes)

public final class NetworkPathWatcher: @unchecked Sendable {
    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "io.clearstack.clearview.netpath")
    private var debounceWork: DispatchWorkItem?
    private var lastSignature: String?

    public init() {}

    public func start(onNetworkChanged: @escaping @Sendable () -> Void) {
        monitor.pathUpdateHandler = { [weak self] path in
            guard let self else { return }
            let interfaces = path.availableInterfaces.map { "\($0.name):\($0.type)" }.sorted().joined(separator: ",")
            let sig = "\(path.status)|\(interfaces)"
            guard self.lastSignature != nil else {
                self.lastSignature = sig
                return
            }
            guard sig != self.lastSignature else { return }
            self.lastSignature = sig

            self.debounceWork?.cancel()
            let work = DispatchWorkItem { onNetworkChanged() }
            self.debounceWork = work
            self.queue.asyncAfter(deadline: .now() + 1.5, execute: work)
        }
        monitor.start(queue: queue)
    }

    public func stop() {
        debounceWork?.cancel()
        monitor.cancel()
    }
}
