import Foundation

// MARK: - Host Configuration

public enum OverlayNetworkKind: String, Codable, Sendable, Equatable {
    case defined
    case tailscale
    case standard

    public var shortBadge: String? {
        switch self {
        case .defined: return "DN"
        case .tailscale: return "TS"
        case .standard: return nil
        }
    }

    public var displayName: String? {
        switch self {
        case .defined: return "DEFINED"
        case .tailscale: return "TAILSCALE"
        case .standard: return nil
        }
    }
}

public struct HealthThresholds: Codable, Sendable, Hashable {
    public var cpuWarnPercent: Double
    public var memWarnPercent: Double
    public var diskWarnPercent: Double
    public var loadPerCoreWarn: Double

    public init(
        cpuWarnPercent: Double = 90.0,
        memWarnPercent: Double = 90.0,
        diskWarnPercent: Double = 85.0,
        loadPerCoreWarn: Double = 1.5
    ) {
        self.cpuWarnPercent = cpuWarnPercent
        self.memWarnPercent = memWarnPercent
        self.diskWarnPercent = diskWarnPercent
        self.loadPerCoreWarn = loadPerCoreWarn
    }
}

/// A server reached through another one (OpenSSH `ProxyJump`, one hop). See docs/signin-privacy.md, "Jump host".
public struct JumpHost: Codable, Sendable, Hashable {
    public var hostname: String
    public var port: Int
    public var username: String
    /// nil: sign in the same way as the server.
    public var signIn: SignInMethod?
    /// The jump host's key the person confirmed, bound to its address and port.
    public var hostKeyPin: HostKeyPin?

    public init(hostname: String, port: Int = 22, username: String, signIn: SignInMethod? = nil, hostKeyPin: HostKeyPin? = nil) {
        self.hostname = hostname.trimmingCharacters(in: .whitespacesAndNewlines)
        self.port = port
        self.username = username.trimmingCharacters(in: .whitespacesAndNewlines)
        self.signIn = signIn
        self.hostKeyPin = hostKeyPin
    }

    public var endpoint: HostEndpoint { HostEndpoint(host: hostname, port: port) }

    /// The confirmed fingerprint, only while the pin is for the current address and port.
    public var confirmedFingerprint: String? {
        guard let hostKeyPin, hostKeyPin.endpoint == endpoint else { return nil }
        return hostKeyPin.fingerprint
    }
}

public struct HostConfig: Codable, Sendable, Identifiable, Hashable {
    public static let localhostID = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!

    public let id: UUID
    public var displayName: String
    public var group: String?
    public var hostname: String
    public var port: Int
    public var username: String
    public var signIn: SignInMethod
    /// The host key the person confirmed, and for which endpoint. Stored with the config so both commit in one write.
    public var hostKeyPin: HostKeyPin?
    public var collectDockerStats: Bool
    /// AI-agent and MCP details. Off for servers until switched on; This Mac's comes from Settings.
    public var collectAgents: Bool
    public var thresholds: HealthThresholds
    public var isLocal: Bool
    /// The jump host this server is reached through, if any.
    public var jump: JumpHost?

    public init(
        id: UUID = UUID(),
        displayName: String,
        group: String? = nil,
        hostname: String,
        port: Int = 22,
        username: String,
        signIn: SignInMethod = .notChosen,
        hostKeyPin: HostKeyPin? = nil,
        collectDockerStats: Bool = true,
        collectAgents: Bool = false,
        thresholds: HealthThresholds = HealthThresholds(),
        isLocal: Bool = false,
        jump: JumpHost? = nil
    ) {
        self.id = id
        self.displayName = displayName
        self.group = group?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        self.hostname = hostname.trimmingCharacters(in: .whitespacesAndNewlines)
        self.port = port
        self.username = username.trimmingCharacters(in: .whitespacesAndNewlines)
        self.signIn = signIn
        self.hostKeyPin = hostKeyPin
        self.collectDockerStats = collectDockerStats
        self.collectAgents = collectAgents
        self.thresholds = thresholds
        self.isLocal = isLocal
        self.jump = jump
    }

    public static func makeLocalhost(collectAgents: Bool = true) -> HostConfig {
        HostConfig(
            id: localhostID,
            displayName: "localhost",
            group: "This Mac",
            hostname: "127.0.0.1",
            port: 0,
            username: "",
            collectDockerStats: false,
            collectAgents: collectAgents,
            isLocal: true
        )
    }

    public var endpoint: HostEndpoint { HostEndpoint(host: hostname, port: port) }

    /// The confirmed fingerprint, only while the pin is for the current address and port.
    public var confirmedFingerprint: String? {
        guard let hostKeyPin, hostKeyPin.endpoint == endpoint else { return nil }
        return hostKeyPin.fingerprint
    }

    /// A copy for "Duplicate a server": no confirmed server key, no agent opt-in, new id. The jump host (and its
    /// confirmed key) is the same machine, so it is kept.
    public func duplicated() -> HostConfig {
        HostConfig(
            displayName: "\(displayName) copy",
            group: group,
            hostname: hostname,
            port: port,
            username: username,
            signIn: signIn,
            collectDockerStats: collectDockerStats,
            thresholds: thresholds,
            jump: jump
        )
    }

    private enum CodingKeys: String, CodingKey {
        case id, displayName, group, hostname, port, username, signIn, hostKeyPin
        case collectDockerStats, collectAgents, thresholds, isLocal, jump
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        displayName = try c.decode(String.self, forKey: .displayName)
        group = try c.decodeIfPresent(String.self, forKey: .group)
        hostname = try c.decode(String.self, forKey: .hostname)
        port = try c.decode(Int.self, forKey: .port)
        username = try c.decode(String.self, forKey: .username)
        signIn = try c.decode(SignInMethod.self, forKey: .signIn)
        hostKeyPin = try c.decodeIfPresent(HostKeyPin.self, forKey: .hostKeyPin)
        collectDockerStats = try c.decodeIfPresent(Bool.self, forKey: .collectDockerStats) ?? true
        collectAgents = try c.decodeIfPresent(Bool.self, forKey: .collectAgents) ?? false
        thresholds = try c.decodeIfPresent(HealthThresholds.self, forKey: .thresholds) ?? HealthThresholds()
        isLocal = try c.decodeIfPresent(Bool.self, forKey: .isLocal) ?? false
        jump = try c.decodeIfPresent(JumpHost.self, forKey: .jump)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(displayName, forKey: .displayName)
        try c.encodeIfPresent(group, forKey: .group)
        try c.encode(hostname, forKey: .hostname)
        try c.encode(port, forKey: .port)
        try c.encode(username, forKey: .username)
        try c.encode(signIn, forKey: .signIn)
        try c.encodeIfPresent(hostKeyPin, forKey: .hostKeyPin)
        try c.encode(collectDockerStats, forKey: .collectDockerStats)
        try c.encode(collectAgents, forKey: .collectAgents)
        try c.encode(thresholds, forKey: .thresholds)
        try c.encode(isLocal, forKey: .isLocal)
        try c.encodeIfPresent(jump, forKey: .jump)
    }

    /// Whether `other` reaches the same account on the same machine, by the same route: address, port, user and
    /// jump host. An edit that changes any of these is a new destination, and the AI-agent opt-in, given for the
    /// old one, is switched off (docs/signin-privacy.md, "Privacy").
    public func sameDestination(as other: HostConfig) -> Bool {
        endpoint == other.endpoint && username == other.username
            && jump?.endpoint == other.jump?.endpoint && jump?.username == other.jump?.username
    }

    /// The key files this server signs in with: its own, and the jump host's when that differs.
    public var keyFilePaths: [String] {
        var paths: [String] = []
        for method in [signIn, jump.map { $0.signIn ?? signIn }].compactMap({ $0 }) {
            if case .sshKeyFile(let path) = method, !path.isEmpty, !paths.contains(path) { paths.append(path) }
        }
        return paths
    }

    public var connectionString: String {
        if isLocal { return "This Mac · Native (No SSH)" }
        let base = "\(username)@\(hostname):\(port)"
        return jump.map { "\(base) via \($0.username)@\($0.hostname)" } ?? base
    }

    public var normalizedGroup: String {
        group?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? "Ungrouped"
    }

    public var overlayKind: OverlayNetworkKind {
        // What this Mac reaches is the first hop: the jump host when there is one.
        isLocal ? .standard : OverlayClassifier.classify(host: jump?.hostname ?? hostname)
    }
}

// MARK: - Polling Cadence

public enum AutoRefreshInterval: Int, CaseIterable, Codable, Sendable, Identifiable {
    case off = 0
    case fiveSeconds = 5
    case fifteenSeconds = 15
    case thirtySeconds = 30
    case sixtySeconds = 60

    public var id: Int { rawValue }

    public var label: String {
        switch self {
        case .off: return "Off"
        case .fiveSeconds: return "5s"
        case .fifteenSeconds: return "15s"
        case .thirtySeconds: return "30s"
        case .sixtySeconds: return "60s"
        }
    }

    public var timeInterval: TimeInterval? {
        rawValue > 0 ? TimeInterval(rawValue) : nil
    }
}

// MARK: - Telemetry Models

public enum HostStatus: String, Codable, Sendable, Equatable {
    case online
    case degraded
    case overlayUnreachable
    case offline
    case authError
    case connecting

    public var isReachable: Bool {
        self == .online || self == .degraded
    }

    public var label: String {
        switch self {
        case .online: return "Online"
        case .degraded: return "Degraded"
        case .overlayUnreachable: return "VPN Unreachable"
        case .offline: return "Offline"
        case .authError: return "Auth Error"
        case .connecting: return "Connecting"
        }
    }
}

public struct RawCPUTicks: Codable, Sendable, Equatable {
    public let nonIdle: UInt64
    public let iowait: UInt64
    public let total: UInt64

    public init(nonIdle: UInt64, iowait: UInt64, total: UInt64) {
        self.nonIdle = nonIdle
        self.iowait = iowait
        self.total = total
    }
}

public struct RawDiskCounters: Codable, Sendable, Equatable {
    public let readSectors: UInt64
    public let writeSectors: UInt64

    public init(readSectors: UInt64, writeSectors: UInt64) {
        self.readSectors = readSectors
        self.writeSectors = writeSectors
    }
}

public struct RawNetCounters: Codable, Sendable, Equatable {
    public let rxBytes: UInt64
    public let txBytes: UInt64

    public init(rxBytes: UInt64, txBytes: UInt64) {
        self.rxBytes = rxBytes
        self.txBytes = txBytes
    }
}

public struct DiskMount: Codable, Sendable, Equatable, Identifiable {
    public var id: String { mountPoint }
    public let filesystem: String
    public let mountPoint: String
    public let totalBytes: UInt64
    public let usedBytes: UInt64
    public let availableBytes: UInt64

    public init(
        filesystem: String,
        mountPoint: String,
        totalBytes: UInt64,
        usedBytes: UInt64,
        availableBytes: UInt64
    ) {
        self.filesystem = filesystem
        self.mountPoint = mountPoint
        self.totalBytes = totalBytes
        self.usedBytes = usedBytes
        self.availableBytes = availableBytes
    }

    public var usedPercent: Double {
        totalBytes > 0 ? (Double(usedBytes) / Double(totalBytes)) * 100.0 : 0
    }
}

public struct DockerContainer: Codable, Sendable, Equatable, Identifiable {
    public var id: String { name }
    public let name: String
    public let state: String
    public let status: String
    public let image: String
    public let cpuPercent: Double?
    public let memUsageBytes: UInt64?
    public let memLimitBytes: UInt64?
    public let memPercent: Double?
    public let netIO: String?
    public let pids: Int?

    public init(
        name: String,
        state: String,
        status: String,
        image: String,
        cpuPercent: Double? = nil,
        memUsageBytes: UInt64? = nil,
        memLimitBytes: UInt64? = nil,
        memPercent: Double? = nil,
        netIO: String? = nil,
        pids: Int? = nil
    ) {
        self.name = name
        self.state = state
        self.status = status
        self.image = image
        self.cpuPercent = cpuPercent
        self.memUsageBytes = memUsageBytes
        self.memLimitBytes = memLimitBytes
        self.memPercent = memPercent
        self.netIO = netIO
        self.pids = pids
    }

    public var isRunning: Bool {
        state.lowercased() == "running"
    }

    public var isUnhealthy: Bool {
        let lowerState = state.lowercased()
        let lowerStatus = status.lowercased()
        return lowerState == "restarting"
            || lowerState == "dead"
            || lowerStatus.contains("unhealthy")
    }
}

public enum DockerAccessState: Codable, Sendable, Equatable {
    case available(version: String?, containers: [DockerContainer])
    case permissionDenied
    case notInstalled

    public var containers: [DockerContainer] {
        if case .available(_, let list) = self { return list }
        return []
    }

    public var runningCount: Int {
        containers.filter(\.isRunning).count
    }

    public var unhealthyCount: Int {
        containers.filter(\.isUnhealthy).count
    }
}

public enum SystemdState: Codable, Sendable, Equatable {
    case available(failedUnits: [String])
    case unavailable

    public var failedUnits: [String] {
        if case .available(let units) = self { return units }
        return []
    }
}

public struct ProcessItem: Codable, Sendable, Equatable, Identifiable {
    public var id: Int { pid }
    public let pid: Int
    public let user: String
    public let cpuPercent: Double
    public let memPercent: Double
    public let command: String

    public init(pid: Int, user: String, cpuPercent: Double, memPercent: Double, command: String) {
        self.pid = pid
        self.user = user
        self.cpuPercent = cpuPercent
        self.memPercent = memPercent
        self.command = command
    }
}

// MARK: - Learned Host Capabilities (Cached Until Refresh / Force Refresh)

public struct HostCapabilities: Codable, Sendable, Equatable {
    public var hasSystemd: Bool
    public var hasDocker: Bool
    public var hasIncus: Bool
    public var hasColima: Bool
    public var hasOrbStack: Bool
    public var hasTart: Bool
    public var hasLima: Bool
    public var hasVirsh: Bool
    public var hasOllama: Bool
    public var hasPortProbe: Bool
    public var agentHarnesses: [AgentHarness]
    public var learnedAt: Date

    public init(
        hasSystemd: Bool = false,
        hasDocker: Bool = false,
        hasIncus: Bool = false,
        hasColima: Bool = false,
        hasOrbStack: Bool = false,
        hasTart: Bool = false,
        hasLima: Bool = false,
        hasVirsh: Bool = false,
        hasOllama: Bool = false,
        hasPortProbe: Bool = false,
        agentHarnesses: [AgentHarness] = [],
        learnedAt: Date = Date()
    ) {
        self.hasSystemd = hasSystemd
        self.hasDocker = hasDocker
        self.hasIncus = hasIncus
        self.hasColima = hasColima
        self.hasOrbStack = hasOrbStack
        self.hasTart = hasTart
        self.hasLima = hasLima
        self.hasVirsh = hasVirsh
        self.hasOllama = hasOllama
        self.hasPortProbe = hasPortProbe
        self.agentHarnesses = agentHarnesses
        self.learnedAt = learnedAt
    }

    public var hasAnyVMEngine: Bool {
        hasIncus || hasColima || hasOrbStack || hasTart || hasLima || hasVirsh
    }
}

// MARK: - Per-Node Metrics Inventory & Permission Status

public enum MetricInventoryStatus: String, Codable, Sendable, Equatable {
    case active        // Will display — zero sudo verified
    case needsAccess   // Installed, but permission/group needed (actionable fix provided)
    case skipped       // Not installed on host — cached & skipped in steady-state polling
}

public struct NodeMetricInventoryItem: Codable, Sendable, Equatable, Identifiable {
    public var id: String { name }
    public let name: String
    public let status: MetricInventoryStatus
    public let detail: String
    public let requirement: String
    public let guidance: String?

    public init(
        name: String,
        status: MetricInventoryStatus,
        detail: String,
        requirement: String,
        guidance: String? = nil
    ) {
        self.name = name
        self.status = status
        self.detail = detail
        self.requirement = requirement
        self.guidance = guidance
    }
}

public struct NodeMetricInventory: Sendable, Equatable {
    public let items: [NodeMetricInventoryItem]
    public let learnedAt: Date?

    public var activeItems: [NodeMetricInventoryItem] { items.filter { $0.status == .active } }
    public var needsAccessItems: [NodeMetricInventoryItem] { items.filter { $0.status == .needsAccess } }
    public var skippedItems: [NodeMetricInventoryItem] { items.filter { $0.status == .skipped } }

    public var activeCount: Int { activeItems.count }
    public var totalCount: Int { items.count }

    public static func build(host: HostConfig, snapshot: HostSnapshot?) -> NodeMetricInventory {
        let caps = snapshot?.capabilities
        let user = host.username.isEmpty ? "$USER" : host.username
        var items: [NodeMetricInventoryItem] = []

        // 1. Core Host Metrics
        let coreDetail: String = {
            if let snap = snapshot, snap.status.isReachable {
                let cores = snap.cpuCores.map { "\($0) vCPU" } ?? "CPU"
                return "\(cores) · RAM · Disk · Net"
            }
            return "Awaiting connection"
        }()
        items.append(NodeMetricInventoryItem(
            name: "Core Host Metrics",
            status: (snapshot?.status.isReachable ?? false) ? .active : .needsAccess,
            detail: coreDetail,
            requirement: host.isLocal ? "Native Mach/BSD (No SSH)" : "/proc, df, netstat (standard user)"
        ))

        // 2. Systemd Units (Linux only)
        if !host.isLocal {
            if case .available(let failed) = snapshot?.systemd {
                items.append(NodeMetricInventoryItem(
                    name: "Systemd Units",
                    status: .active,
                    detail: failed.isEmpty ? "0 failed units" : "\(failed.count) failed",
                    requirement: "systemctl --failed (standard user)"
                ))
            } else if caps?.hasSystemd == false {
                items.append(NodeMetricInventoryItem(
                    name: "Systemd Units",
                    status: .skipped,
                    detail: "Not installed",
                    requirement: "Linux systemd"
                ))
            }
        }

        // 3. Virtual Machines (Incus, Colima, OrbStack, Tart, Lima, KVM)
        let vmEngines = snapshot?.vmEngines ?? []
        if !vmEngines.isEmpty || (caps?.hasAnyVMEngine ?? false) {
            let names = vmEngines.isEmpty ? "VM engine detected" : vmEngines.map { "\($0.name) (\($0.state))" }.joined(separator: " · ")
            let vmCount = snapshot?.virtualMachines.count ?? 0
            items.append(NodeMetricInventoryItem(
                name: "Virtual Machines",
                status: .active,
                detail: "\(names) · \(vmCount) VM(s)",
                requirement: "Incus / Colima / OrbStack / Tart / Lima / KVM"
            ))
        } else {
            items.append(NodeMetricInventoryItem(
                name: "Virtual Machines",
                status: .skipped,
                detail: "No VM engine installed (0 poll cost)",
                requirement: "incus, colima, orb, tart, limactl, or virsh"
            ))
        }

        // 4. Docker Containers
        switch snapshot?.docker {
        case .available(let ver, let ctrs):
            items.append(NodeMetricInventoryItem(
                name: "Docker Containers",
                status: .active,
                detail: "Docker \(ver ?? "") · \(ctrs.count) container(s)".trimmingCharacters(in: .whitespaces),
                requirement: "docker group socket access"
            ))
        case .permissionDenied:
            let isMac = host.isLocal || (snapshot?.osPrettyName?.lowercased().contains("macos") ?? false)
            let guidanceText: String = isMac
                ? "Start Docker Desktop, OrbStack, or Colima on this Mac, then click Refresh."
                : "Verify the Docker daemon is running and that your SSH account has access to the Docker socket (no runtime sudo needed)."
            items.append(NodeMetricInventoryItem(
                name: "Docker Containers",
                status: .needsAccess,
                detail: isMac ? "Docker daemon unreachable or stopped" : "Docker socket access denied",
                requirement: isMac ? "Running Docker Desktop / OrbStack / Colima" : "Docker socket access (SSH account: \(user))",
                guidance: guidanceText
            ))
        case .notInstalled, .none:
            items.append(NodeMetricInventoryItem(
                name: "Docker Containers",
                status: .skipped,
                detail: "Not installed (0 poll cost)",
                requirement: "Docker Engine / OrbStack / Colima"
            ))
        }

        // 5. Dev Ports & Local AI (Ollama)
        if (caps?.hasPortProbe ?? false) || !(snapshot?.devPorts.isEmpty ?? true) {
            let portCount = snapshot?.devPorts.count ?? 0
            let llmCount = snapshot?.localLLMs.count ?? 0
            items.append(NodeMetricInventoryItem(
                name: "Dev Ports & Local AI",
                status: .active,
                detail: "\(portCount) listener(s)\(llmCount > 0 ? " · \(llmCount) LLM" : "")",
                requirement: "ss / lsof + ollama ps"
            ))
        } else {
            items.append(NodeMetricInventoryItem(
                name: "Dev Ports & Local AI",
                status: .skipped,
                detail: "ss / lsof unavailable",
                requirement: "ss or lsof"
            ))
        }

        // 6. Coding Agents & MCP Servers
        let harnesses = caps?.agentHarnesses ?? []
        let sessCount = snapshot?.agentSessions.count ?? 0
        let mcpCount = snapshot?.mcpServers.count ?? 0
        if !harnesses.isEmpty || sessCount > 0 || mcpCount > 0 {
            let labels = harnesses.prefix(3).map(\.displayName).joined(separator: " · ")
            items.append(NodeMetricInventoryItem(
                name: "Agents & MCP Servers",
                status: .active,
                detail: "\(labels.isEmpty ? "Detected" : labels) · \(sessCount) sess · \(mcpCount) MCP",
                requirement: "~/.claude, ~/.pi, ~/.codex, ~/.gemini, mcp configs"
            ))
        } else if host.isLocal {
            items.append(NodeMetricInventoryItem(
                name: "Agents & MCP Servers",
                status: .skipped,
                detail: "No local agent folders readable",
                requirement: "~/.claude, ~/.pi, ~/.codex, ~/.gemini"
            ))
        } else {
            items.append(NodeMetricInventoryItem(
                name: "Agents & MCP Servers",
                status: .skipped,
                detail: "No agent configs found (0 poll cost)",
                requirement: "Claude Code, Pi, Codex, Antigravity, OpenCode"
            ))
        }

        return NodeMetricInventory(items: items, learnedAt: caps?.learnedAt)
    }
}

// MARK: - Virtual Machines & Engines

public struct VMEngineStatus: Codable, Sendable, Equatable, Identifiable {
    public var id: String { name }
    public let name: String
    public let state: String
    public let isRunning: Bool

    public init(name: String, state: String, isRunning: Bool) {
        self.name = name
        self.state = state
        self.isRunning = isRunning
    }
}

public struct VirtualMachine: Codable, Sendable, Equatable, Identifiable {
    public var id: String { "\(engine):\(name)" }
    public let name: String
    public let engine: String
    public let state: String
    public let vcpus: Int?
    public let memSummary: String?
    public let ipAddress: String?
    public let osLabel: String?

    public init(
        name: String,
        engine: String,
        state: String,
        vcpus: Int? = nil,
        memSummary: String? = nil,
        ipAddress: String? = nil,
        osLabel: String? = nil
    ) {
        self.name = name
        self.engine = engine
        self.state = state
        self.vcpus = vcpus
        self.memSummary = memSummary
        self.ipAddress = ipAddress
        self.osLabel = osLabel
    }

    public var isRunning: Bool {
        let lower = state.lowercased()
        return lower == "running" || lower == "active" || lower == "started"
    }
}

// MARK: - Dev Ports & Local AI Runtimes

public struct DevPortItem: Codable, Sendable, Equatable, Identifiable {
    /// Where `process` came from. A server shows the process name only for the signed-in user's own processes,
    /// so a port run by root or Docker is named from Docker's port mappings or, failing that, guessed.
    public enum Source: String, Codable, Sendable {
        case process     // the listening process, from ss or lsof
        case container   // a published Docker port; `process` is the container name
        case guess       // a well-known port; `process` is the usual service
        case unknown     // nothing known; `process` is "listen"
    }

    public var id: String { "\(port):\(process)" }
    public let port: Int
    public let process: String
    public let isMCP: Bool
    public let source: Source

    public init(port: Int, process: String, isMCP: Bool = false, source: Source = .process) {
        self.port = port
        self.process = process
        self.isMCP = isMCP
        self.source = source
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        port = try c.decode(Int.self, forKey: .port)
        process = try c.decode(String.self, forKey: .process)
        isMCP = try c.decode(Bool.self, forKey: .isMCP)
        source = try c.decodeIfPresent(Source.self, forKey: .source) ?? .process
    }

    /// The same port with the MCP mark removed, for hosts where AI-agent details are off.
    public var withoutAgentData: DevPortItem { DevPortItem(port: port, process: process, source: source) }
}

public struct LocalLLMModel: Codable, Sendable, Equatable, Identifiable {
    public var id: String { "\(runtime):\(modelName)" }
    public let runtime: String
    public let modelName: String
    public let sizeText: String?

    public init(runtime: String, modelName: String, sizeText: String? = nil) {
        self.runtime = runtime
        self.modelName = modelName
        self.sizeText = sizeText
    }
}

public struct MCPServerItem: Codable, Sendable, Equatable, Identifiable {
    public var id: String { "\(source):\(name)" }
    public let name: String
    public let transport: String   // "http", "sse", "stdio"
    public let source: String      // e.g. "Antigravity", "Claude Code", "Codex", "Cursor", "Process"
    public let isRunning: Bool

    public init(
        name: String,
        transport: String,
        source: String,
        isRunning: Bool
    ) {
        self.name = name
        self.transport = transport
        self.source = source
        self.isRunning = isRunning
    }
}

// MARK: - 2026 Multi-Session Coding Agents

public enum AgentHarness: String, CaseIterable, Codable, Sendable, Equatable, Hashable, Identifiable {
    case claudeCode
    case pi
    case codex
    case antigravity
    case geminiCLI
    case openCode
    case cursor
    case copilot
    case aider
    case goose

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .claudeCode: return "Claude Code"
        case .pi: return "Pi"
        case .codex: return "Codex CLI"
        case .antigravity: return "Antigravity"
        case .geminiCLI: return "Gemini CLI"
        case .openCode: return "OpenCode"
        case .cursor: return "Cursor Agent"
        case .copilot: return "Copilot CLI"
        case .aider: return "Aider"
        case .goose: return "Goose"
        }
    }

    public var sessionRootHint: String {
        switch self {
        case .claudeCode: return "~/.claude/projects"
        case .pi: return "~/.pi/agent/sessions"
        case .codex: return "~/.codex/sessions"
        case .antigravity: return "~/.gemini/antigravity-cli"
        case .geminiCLI: return "~/.gemini/tmp"
        case .openCode: return "~/.local/share/opencode"
        case .cursor: return "~/.cursor/chats"
        case .copilot: return "~/.copilot/session-state"
        case .aider: return "process"
        case .goose: return "~/.local/share/goose"
        }
    }
}

public enum AgentActivityState: String, Codable, Sendable, Equatable {
    case working
    case waiting
    case recent

    public var label: String {
        switch self {
        case .working: return "Working"
        case .waiting: return "Waiting"
        case .recent: return "Recent"
        }
    }

    public var sortRank: Int {
        switch self {
        case .working: return 0
        case .waiting: return 1
        case .recent: return 2
        }
    }
}

public struct AgentSession: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let harness: AgentHarness
    public let project: String
    public let sessionLabel: String?
    public let state: AgentActivityState
    public let pid: Int?
    public let cpuPercent: Double?
    public let memBytes: UInt64?
    public let turns: Int?
    public let detail: String?
    public let lastActiveAt: Date?

    public init(
        id: String,
        harness: AgentHarness,
        project: String,
        sessionLabel: String? = nil,
        state: AgentActivityState,
        pid: Int? = nil,
        cpuPercent: Double? = nil,
        memBytes: UInt64? = nil,
        turns: Int? = nil,
        detail: String? = nil,
        lastActiveAt: Date? = nil
    ) {
        self.id = id
        self.harness = harness
        self.project = project
        self.sessionLabel = sessionLabel
        self.state = state
        self.pid = pid
        self.cpuPercent = cpuPercent
        self.memBytes = memBytes
        self.turns = turns
        self.detail = detail
        self.lastActiveAt = lastActiveAt
    }

    public var isActive: Bool {
        state == .working || state == .waiting
    }
}

public struct HostSnapshot: Codable, Sendable, Equatable {
    public let hostID: UUID
    public let collectedAt: Date
    public let status: HostStatus
    public let latencyMs: Int?
    public let errorMessage: String?

    // Identity
    public let hostname: String?
    public let osPrettyName: String?
    public let kernelRelease: String?
    public let architecture: String?
    public let uptimeSeconds: TimeInterval?

    // CPU & Thermal
    public let cpuCores: Int?
    public let load1m: Double?
    public let load5m: Double?
    public let load15m: Double?
    public let cpuUsagePercent: Double?
    public let ioWaitPercent: Double?
    public let cpuTemperatureC: Double?
    public let rawCPUTicks: RawCPUTicks?

    // Memory & Swap
    public let memTotalBytes: UInt64?
    public let memAvailableBytes: UInt64?
    public let memUsedBytes: UInt64?
    public let swapTotalBytes: UInt64?
    public let swapUsedBytes: UInt64?

    // Storage & Disk I/O
    public let mounts: [DiskMount]
    public let diskReadBytesPerSec: Double?
    public let diskWriteBytesPerSec: Double?
    public let rawDiskCounters: RawDiskCounters?

    // Network
    public let netRxBytesPerSec: Double?
    public let netTxBytesPerSec: Double?
    public let rawNetCounters: RawNetCounters?

    // Progressive blocks
    public let systemd: SystemdState
    public let docker: DockerAccessState
    public let collectedFreshDockerStats: Bool
    public let vmEngines: [VMEngineStatus]
    public let virtualMachines: [VirtualMachine]
    public var devPorts: [DevPortItem]
    public let localLLMs: [LocalLLMModel]
    public var agentSessions: [AgentSession]
    public var mcpServers: [MCPServerItem]
    public var capabilities: HostCapabilities?
    public let topProcesses: [ProcessItem]
    public let rawTextSummary: String?

    public init(
        hostID: UUID,
        collectedAt: Date,
        status: HostStatus,
        latencyMs: Int?,
        errorMessage: String?,
        hostname: String?,
        osPrettyName: String?,
        kernelRelease: String?,
        architecture: String?,
        uptimeSeconds: TimeInterval?,
        cpuCores: Int?,
        load1m: Double?,
        load5m: Double?,
        load15m: Double?,
        cpuUsagePercent: Double?,
        ioWaitPercent: Double?,
        cpuTemperatureC: Double?,
        rawCPUTicks: RawCPUTicks?,
        memTotalBytes: UInt64?,
        memAvailableBytes: UInt64?,
        memUsedBytes: UInt64?,
        swapTotalBytes: UInt64?,
        swapUsedBytes: UInt64?,
        mounts: [DiskMount],
        diskReadBytesPerSec: Double?,
        diskWriteBytesPerSec: Double?,
        rawDiskCounters: RawDiskCounters?,
        netRxBytesPerSec: Double?,
        netTxBytesPerSec: Double?,
        rawNetCounters: RawNetCounters?,
        systemd: SystemdState,
        docker: DockerAccessState,
        collectedFreshDockerStats: Bool = false,
        vmEngines: [VMEngineStatus] = [],
        virtualMachines: [VirtualMachine] = [],
        devPorts: [DevPortItem] = [],
        localLLMs: [LocalLLMModel] = [],
        agentSessions: [AgentSession] = [],
        mcpServers: [MCPServerItem] = [],
        capabilities: HostCapabilities? = nil,
        topProcesses: [ProcessItem],
        rawTextSummary: String?
    ) {
        self.hostID = hostID
        self.collectedAt = collectedAt
        self.status = status
        self.latencyMs = latencyMs
        self.errorMessage = errorMessage
        self.hostname = hostname
        self.osPrettyName = osPrettyName
        self.kernelRelease = kernelRelease
        self.architecture = architecture
        self.uptimeSeconds = uptimeSeconds
        self.cpuCores = cpuCores
        self.load1m = load1m
        self.load5m = load5m
        self.load15m = load15m
        self.cpuUsagePercent = cpuUsagePercent
        self.ioWaitPercent = ioWaitPercent
        self.cpuTemperatureC = cpuTemperatureC
        self.rawCPUTicks = rawCPUTicks
        self.memTotalBytes = memTotalBytes
        self.memAvailableBytes = memAvailableBytes
        self.memUsedBytes = memUsedBytes
        self.swapTotalBytes = swapTotalBytes
        self.swapUsedBytes = swapUsedBytes
        self.mounts = mounts
        self.diskReadBytesPerSec = diskReadBytesPerSec
        self.diskWriteBytesPerSec = diskWriteBytesPerSec
        self.rawDiskCounters = rawDiskCounters
        self.netRxBytesPerSec = netRxBytesPerSec
        self.netTxBytesPerSec = netTxBytesPerSec
        self.rawNetCounters = rawNetCounters
        self.systemd = systemd
        self.docker = docker
        self.collectedFreshDockerStats = collectedFreshDockerStats
        self.vmEngines = vmEngines
        self.virtualMachines = virtualMachines
        self.devPorts = devPorts
        self.localLLMs = localLLMs
        self.agentSessions = agentSessions
        self.mcpServers = mcpServers
        self.capabilities = capabilities
        self.topProcesses = topProcesses
        self.rawTextSummary = rawTextSummary
    }

    private enum CodingKeys: String, CodingKey {
        case hostID, collectedAt, status, latencyMs, errorMessage
        case hostname, osPrettyName, kernelRelease, architecture, uptimeSeconds
        case cpuCores, load1m, load5m, load15m, cpuUsagePercent, ioWaitPercent, cpuTemperatureC, rawCPUTicks
        case memTotalBytes, memAvailableBytes, memUsedBytes, swapTotalBytes, swapUsedBytes
        case mounts, diskReadBytesPerSec, diskWriteBytesPerSec, rawDiskCounters
        case netRxBytesPerSec, netTxBytesPerSec, rawNetCounters
        case systemd, docker, collectedFreshDockerStats, vmEngines, virtualMachines, devPorts, localLLMs, agentSessions, mcpServers, capabilities
        case topProcesses, rawTextSummary
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        hostID = try c.decode(UUID.self, forKey: .hostID)
        collectedAt = try c.decode(Date.self, forKey: .collectedAt)
        status = try c.decode(HostStatus.self, forKey: .status)
        latencyMs = try c.decodeIfPresent(Int.self, forKey: .latencyMs)
        errorMessage = try c.decodeIfPresent(String.self, forKey: .errorMessage)
        hostname = try c.decodeIfPresent(String.self, forKey: .hostname)
        osPrettyName = try c.decodeIfPresent(String.self, forKey: .osPrettyName)
        kernelRelease = try c.decodeIfPresent(String.self, forKey: .kernelRelease)
        architecture = try c.decodeIfPresent(String.self, forKey: .architecture)
        uptimeSeconds = try c.decodeIfPresent(TimeInterval.self, forKey: .uptimeSeconds)
        cpuCores = try c.decodeIfPresent(Int.self, forKey: .cpuCores)
        load1m = try c.decodeIfPresent(Double.self, forKey: .load1m)
        load5m = try c.decodeIfPresent(Double.self, forKey: .load5m)
        load15m = try c.decodeIfPresent(Double.self, forKey: .load15m)
        cpuUsagePercent = try c.decodeIfPresent(Double.self, forKey: .cpuUsagePercent)
        ioWaitPercent = try c.decodeIfPresent(Double.self, forKey: .ioWaitPercent)
        cpuTemperatureC = try c.decodeIfPresent(Double.self, forKey: .cpuTemperatureC)
        rawCPUTicks = try c.decodeIfPresent(RawCPUTicks.self, forKey: .rawCPUTicks)
        memTotalBytes = try c.decodeIfPresent(UInt64.self, forKey: .memTotalBytes)
        memAvailableBytes = try c.decodeIfPresent(UInt64.self, forKey: .memAvailableBytes)
        memUsedBytes = try c.decodeIfPresent(UInt64.self, forKey: .memUsedBytes)
        swapTotalBytes = try c.decodeIfPresent(UInt64.self, forKey: .swapTotalBytes)
        swapUsedBytes = try c.decodeIfPresent(UInt64.self, forKey: .swapUsedBytes)
        mounts = try c.decodeIfPresent([DiskMount].self, forKey: .mounts) ?? []
        diskReadBytesPerSec = try c.decodeIfPresent(Double.self, forKey: .diskReadBytesPerSec)
        diskWriteBytesPerSec = try c.decodeIfPresent(Double.self, forKey: .diskWriteBytesPerSec)
        rawDiskCounters = try c.decodeIfPresent(RawDiskCounters.self, forKey: .rawDiskCounters)
        netRxBytesPerSec = try c.decodeIfPresent(Double.self, forKey: .netRxBytesPerSec)
        netTxBytesPerSec = try c.decodeIfPresent(Double.self, forKey: .netTxBytesPerSec)
        rawNetCounters = try c.decodeIfPresent(RawNetCounters.self, forKey: .rawNetCounters)
        systemd = try c.decodeIfPresent(SystemdState.self, forKey: .systemd) ?? .unavailable
        docker = try c.decodeIfPresent(DockerAccessState.self, forKey: .docker) ?? .notInstalled
        collectedFreshDockerStats = try c.decodeIfPresent(Bool.self, forKey: .collectedFreshDockerStats) ?? false
        vmEngines = try c.decodeIfPresent([VMEngineStatus].self, forKey: .vmEngines) ?? []
        virtualMachines = try c.decodeIfPresent([VirtualMachine].self, forKey: .virtualMachines) ?? []
        devPorts = try c.decodeIfPresent([DevPortItem].self, forKey: .devPorts) ?? []
        localLLMs = try c.decodeIfPresent([LocalLLMModel].self, forKey: .localLLMs) ?? []
        agentSessions = try c.decodeIfPresent([AgentSession].self, forKey: .agentSessions) ?? []
        mcpServers = try c.decodeIfPresent([MCPServerItem].self, forKey: .mcpServers) ?? []
        capabilities = try c.decodeIfPresent(HostCapabilities.self, forKey: .capabilities)
        topProcesses = try c.decodeIfPresent([ProcessItem].self, forKey: .topProcesses) ?? []
        rawTextSummary = try c.decodeIfPresent(String.self, forKey: .rawTextSummary)
    }

    public var memUsedPercent: Double? {
        guard let total = memTotalBytes, let used = memUsedBytes, total > 0 else { return nil }
        return (Double(used) / Double(total)) * 100.0
    }

    public var swapUsedPercent: Double? {
        guard let total = swapTotalBytes, let used = swapUsedBytes, total > 0 else { return nil }
        return (Double(used) / Double(total)) * 100.0
    }

    /// Clears AI-agent and MCP details, for hosts where they are switched off.
    /// Drops everything about AI agents, including which listening ports look like MCP servers.
    public mutating func stripAgentData() {
        agentSessions = []
        mcpServers = []
        devPorts = devPorts.map(\.withoutAgentData)
        capabilities?.agentHarnesses = []
    }

    public var rootMount: DiskMount? {
        mounts.first(where: { $0.mountPoint == "/" }) ?? mounts.first
    }

    public static func errorSnapshot(
        hostID: UUID,
        status: HostStatus,
        message: String,
        collectedAt: Date = Date()
    ) -> HostSnapshot {
        HostSnapshot(
            hostID: hostID,
            collectedAt: collectedAt,
            status: status,
            latencyMs: nil,
            errorMessage: message,
            hostname: nil,
            osPrettyName: nil,
            kernelRelease: nil,
            architecture: nil,
            uptimeSeconds: nil,
            cpuCores: nil,
            load1m: nil,
            load5m: nil,
            load15m: nil,
            cpuUsagePercent: nil,
            ioWaitPercent: nil,
            cpuTemperatureC: nil,
            rawCPUTicks: nil,
            memTotalBytes: nil,
            memAvailableBytes: nil,
            memUsedBytes: nil,
            swapTotalBytes: nil,
            swapUsedBytes: nil,
            mounts: [],
            diskReadBytesPerSec: nil,
            diskWriteBytesPerSec: nil,
            rawDiskCounters: nil,
            netRxBytesPerSec: nil,
            netTxBytesPerSec: nil,
            rawNetCounters: nil,
            systemd: .unavailable,
            docker: .notInstalled,
            topProcesses: [],
            rawTextSummary: nil
        )
    }
}

// MARK: - History & Widget Fleet Snapshot

public struct HistorySample: Codable, Sendable, Equatable, Identifiable {
    public var id: Date { timestamp }
    public let timestamp: Date
    public let status: HostStatus
    public let cpuPercent: Double?
    public let ioWaitPercent: Double?
    public let memPercent: Double?
    public let netBytesPerSec: Double?
    public let diskBytesPerSec: Double?

    public init(
        timestamp: Date,
        status: HostStatus,
        cpuPercent: Double?,
        ioWaitPercent: Double?,
        memPercent: Double?,
        netBytesPerSec: Double?,
        diskBytesPerSec: Double?
    ) {
        self.timestamp = timestamp
        self.status = status
        self.cpuPercent = cpuPercent
        self.ioWaitPercent = ioWaitPercent
        self.memPercent = memPercent
        self.netBytesPerSec = netBytesPerSec
        self.diskBytesPerSec = diskBytesPerSec
    }
}

public struct HistoryEvent: Codable, Sendable, Equatable, Identifiable {
    public let id: UUID
    public let timestamp: Date
    public let severity: String
    public let message: String

    public init(id: UUID = UUID(), timestamp: Date = Date(), severity: String, message: String) {
        self.id = id
        self.timestamp = timestamp
        self.severity = severity
        self.message = message
    }
}

public struct NodeHistory: Codable, Sendable, Equatable {
    public var samples: [HistorySample]
    public var events: [HistoryEvent]

    public init(samples: [HistorySample] = [], events: [HistoryEvent] = []) {
        self.samples = samples
        self.events = events
    }
}

/// What the widget may read: only what it draws. No hostnames, users, sign-in, fingerprints or agent data.
public struct WidgetSnapshot: Codable, Sendable, Equatable {
    public static let currentSchemaVersion = 3

    public struct Row: Codable, Sendable, Equatable, Identifiable {
        public let id: UUID
        public let name: String
        public let status: HostStatus
        public let cpuPercent: Double?
        public let memPercent: Double?
        public let diskPercent: Double?
        public let runningContainers: Int

        public init(id: UUID, name: String, status: HostStatus, cpuPercent: Double?, memPercent: Double?, diskPercent: Double?, runningContainers: Int) {
            self.id = id
            self.name = name
            self.status = status
            self.cpuPercent = cpuPercent
            self.memPercent = memPercent
            self.diskPercent = diskPercent
            self.runningContainers = runningContainers
        }
    }

    public let schemaVersion: Int
    public let updatedAt: Date
    public let rows: [Row]

    public init(updatedAt: Date = Date(), rows: [Row]) {
        self.schemaVersion = Self.currentSchemaVersion
        self.updatedAt = updatedAt
        self.rows = rows
    }

    public init(updatedAt: Date = Date(), hosts: [HostConfig], snapshots: [UUID: HostSnapshot]) {
        self.init(updatedAt: updatedAt, rows: hosts.map { host in
            let snap = snapshots[host.id]
            return Row(
                id: host.id,
                name: host.displayName,
                status: snap?.status ?? .connecting,
                cpuPercent: snap?.cpuUsagePercent,
                memPercent: snap?.memUsedPercent,
                diskPercent: snap?.rootMount?.usedPercent,
                runningContainers: snap?.docker.runningCount ?? 0
            )
        })
    }

    public var onlineCount: Int { rows.filter { $0.status.isReachable }.count }
    public var runningContainers: Int { rows.reduce(0) { $0 + $1.runningContainers } }
}

// MARK: - String Helpers

extension String {
    var nilIfEmpty: String? {
        isEmpty ? nil : self
    }
}
