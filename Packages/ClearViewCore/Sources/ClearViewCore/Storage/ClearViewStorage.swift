import Foundation

/// Where ClearView keeps its files. See docs/signin-privacy.md, "Saving".
/// - Private (config, history, ClearView key): Application Support/ClearView. Never shared.
/// - Shared (widget snapshot only): the App Group container, when the app is signed with a team-prefixed group.
public enum ClearViewContainer {
    /// Info.plist key holding `$(TeamIdentifierPrefix)io.clearstack.clearview`.
    public static let appGroupInfoKey = "ClearViewAppGroup"

    public static func privateDirectory(overrideURL: URL? = nil) -> URL {
        if let overrideURL {
            ensureDirectory(overrideURL)
            return overrideURL
        }
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = appSupport.appendingPathComponent("ClearView", isDirectory: true)
        ensureDirectory(dir)
        return dir
    }

    /// The App Group directory, or nil for unsigned builds (no team prefix) and tests. Only the app creates it
    /// (`create`); the widget reads, and never creates or changes anything there.
    public static func sharedDirectory(groupIdentifier: String? = Bundle.main.object(forInfoDictionaryKey: appGroupInfoKey) as? String,
                                       create: Bool = true) -> URL? {
        guard let id = groupIdentifier, !id.isEmpty, !id.hasPrefix("io."), !id.hasPrefix("$("),
              let url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: id)
        else { return nil }
        let dir = url.appendingPathComponent("ClearView", isDirectory: true)
        if create { ensureDirectory(dir) }
        return dir
    }

    /// Only this user may list or read ClearView's files (server addresses, key paths, pins).
    private static func ensureDirectory(_ url: URL) {
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
    }
}

// MARK: - hosts.json (refuses anything it does not understand)

public enum HostConfigStoreError: Error, LocalizedError, Sendable, Equatable {
    case unreadable(String)
    case unknownSchema(Int)
    case duplicateIDs
    case writeFailed(String)

    public var errorDescription: String? {
        switch self {
        case .unreadable(let detail):
            return "hosts.json could not be read (\(detail)). ClearView will not overwrite it."
        case .unknownSchema(let version):
            return "hosts.json was written by a newer ClearView (schema \(version)). ClearView will not overwrite it."
        case .duplicateIDs:
            return "hosts.json lists the same server twice. ClearView will not overwrite it."
        case .writeFailed(let detail):
            return "Could not save servers: \(detail)"
        }
    }
}

public final class HostConfigStore: @unchecked Sendable {
    public static let schemaVersion = 1

    private struct File: Codable {
        let schemaVersion: Int
        let hosts: [HostConfig]
    }

    private struct VersionOnly: Decodable {
        let schemaVersion: Int
    }

    private let fileURL: URL
    private let lock = NSLock()
    private var loadError: HostConfigStoreError?

    public init(baseDirectory: URL? = nil) {
        self.fileURL = ClearViewContainer.privateDirectory(overrideURL: baseDirectory).appendingPathComponent("hosts.json")
    }

    public var loadFailure: HostConfigStoreError? {
        lock.withLock { loadError }
    }

    /// Loads servers. On any failure returns [] and remembers the error; `save` then refuses.
    public func load() -> [HostConfig] {
        lock.lock()
        defer { lock.unlock() }
        loadError = nil
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return [] }
        do {
            let data = try Data(contentsOf: fileURL)
            let decoder = JSONDecoder()
            let version = try decoder.decode(VersionOnly.self, from: data).schemaVersion
            guard version == Self.schemaVersion else { throw HostConfigStoreError.unknownSchema(version) }
            let hosts = try decoder.decode(File.self, from: data).hosts
            guard Set(hosts.map(\.id)).count == hosts.count else { throw HostConfigStoreError.duplicateIDs }
            return hosts
        } catch let error as HostConfigStoreError {
            loadError = error
        } catch {
            loadError = .unreadable(error.localizedDescription)
        }
        return []
    }

    /// Writes all servers atomically. Throws, and writes nothing, if the last load failed or ids repeat.
    public func save(_ hosts: [HostConfig]) throws {
        lock.lock()
        defer { lock.unlock() }
        if let loadError { throw loadError }
        guard Set(hosts.map(\.id)).count == hosts.count else { throw HostConfigStoreError.duplicateIDs }
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(File(schemaVersion: Self.schemaVersion, hosts: hosts)).write(to: fileURL, options: .atomic)
        } catch {
            throw HostConfigStoreError.writeFailed(error.localizedDescription)
        }
    }
}

// MARK: - Committing a server (compare-and-set on the confirmed host key)

public enum HostCommitError: Error, LocalizedError, Sendable, Equatable {
    case observationForOtherServer
    case staleConfirmation
    case staleEdit
    case invalidPort

    public var errorDescription: String? {
        switch self {
        case .observationForOtherServer:
            return "The address changed after the server key was checked. Test the connection again."
        case .staleConfirmation:
            return "This server's key changed again since you checked it. Test the connection again."
        case .staleEdit:
            return "This server was changed somewhere else while you were editing it. Close this window and open it again."
        case .invalidPort:
            return "A port must be a whole number from 1 to 65535."
        }
    }
}

public extension HostConfigStore {
    /// The server list after adding or replacing `draft`. Compare-and-set: the stored record must still be
    /// `base`, the record the edit started from (nil when adding), so an old edit window cannot undo a newer
    /// change. A draft can never bring its own pins: each hop's pin (the server's, and the jump host's) is either
    /// the stored record's, or a confirmed observation for that hop, and only if the record's current confirmed
    /// key for that hop is still the one the observation replaces. At most one observation per hop.
    /// `duplicating` is the server a new one was copied from, as the copy's window saw it. Compare-and-set like an
    /// edit: the stored record must still be exactly that, so the copy was tested against the jump pin it saves.
    /// Its jump host's pin is kept while the copy uses the same jump address and port (the same machine), and
    /// comes from the stored record, never from the draft.
    static func applying(_ draft: HostConfig, editing base: HostConfig? = nil, duplicating source: HostConfig? = nil,
                         confirming observations: [HostKeyObservation], to hosts: [HostConfig]) throws -> [HostConfig] {
        let existing = hosts.first { $0.id == draft.id }
        guard existing == base else { throw HostCommitError.staleEdit }
        let storedSource = source.flatMap { source in hosts.first { $0.id == source.id } }
        if let source, existing == nil {
            guard storedSource == source else { throw HostCommitError.staleEdit }
        }
        let ports = [draft.port] + (draft.jump.map { [$0.port] } ?? [])
        guard ports.allSatisfy({ (1...65_535).contains($0) }) else { throw HostCommitError.invalidPort }
        guard Set(observations.map(\.role)).count == observations.count else { throw HostCommitError.observationForOtherServer }
        for observation in observations where !observation.matches(draft) {
            throw HostCommitError.observationForOtherServer
        }
        var host = draft
        let server = observations.first { $0.role == .server }
        if let server {
            // The saved pin counts for the address it was confirmed for, as in a connection test of this draft.
            let current = existing?.hostKeyPin.flatMap { $0.endpoint == draft.endpoint ? $0.fingerprint : nil }
            guard current == server.replacing else { throw HostCommitError.staleConfirmation }
            host.hostKeyPin = HostKeyPin(endpoint: draft.endpoint, fingerprint: server.fingerprint)
        } else {
            host.hostKeyPin = existing?.hostKeyPin
        }
        if var jump = host.jump {
            let baseline = Self.jumpPinBaseline(for: jump, editing: existing, duplicating: existing == nil ? storedSource : nil)
            if let observation = observations.first(where: { $0.role == .jump }) {
                let current = baseline?.endpoint == jump.endpoint ? baseline?.fingerprint : nil
                guard current == observation.replacing else { throw HostCommitError.staleConfirmation }
                jump.hostKeyPin = HostKeyPin(endpoint: jump.endpoint, fingerprint: observation.fingerprint)
            } else {
                jump.hostKeyPin = baseline
            }
            host.jump = jump
        }
        var next = hosts
        if let index = next.firstIndex(where: { $0.id == host.id }) {
            next[index] = host
        } else {
            next.append(host)
        }
        return next
    }

    /// The jump host pin a draft's jump host starts from: the edited server's saved pin, or the duplicated server's
    /// while the copy uses the same jump address and port. The sheet tests with this same pin, so a test and the
    /// save it allows agree. Never the draft's own pin.
    static func jumpPinBaseline(for jump: JumpHost, editing existing: HostConfig?, duplicating source: HostConfig?) -> HostKeyPin? {
        if let existing { return existing.jump?.hostKeyPin }
        guard let sourceJump = source?.jump, sourceJump.endpoint == jump.endpoint else { return nil }
        return sourceJump.hostKeyPin
    }

    /// Applies and saves in one step. Returns the new list only if it was written.
    func commit(_ draft: HostConfig, editing base: HostConfig? = nil, duplicating source: HostConfig? = nil,
                confirming observations: [HostKeyObservation], to hosts: [HostConfig]) throws -> [HostConfig] {
        let next = try Self.applying(draft, editing: base, duplicating: source, confirming: observations, to: hosts)
        try save(next)
        return next
    }
}

// MARK: - Bounded Local History Ring Store (1,440 samples / node)

public actor HistoryRingStore {
    public let maxSamplesPerNode: Int
    public let maxEventsPerNode: Int
    private let fileURL: URL
    private var historyByHost: [UUID: NodeHistory]

    public init(
        baseDirectory: URL? = nil,
        maxSamplesPerNode: Int = 1_440,
        maxEventsPerNode: Int = 100
    ) {
        self.maxSamplesPerNode = maxSamplesPerNode
        self.maxEventsPerNode = maxEventsPerNode
        self.fileURL = ClearViewContainer.privateDirectory(overrideURL: baseDirectory)
            .appendingPathComponent("history.json")
        if let data = try? Data(contentsOf: fileURL),
           let decoded = try? TolerantJSON.decoder().decode([UUID: NodeHistory].self, from: data)
        {
            self.historyByHost = decoded
        } else {
            self.historyByHost = [:]
        }
    }

    public func history(for hostID: UUID) -> NodeHistory {
        historyByHost[hostID] ?? NodeHistory()
    }

    public func record(snapshot: HostSnapshot, previous: HostSnapshot?) {
        var entry = historyByHost[snapshot.hostID] ?? NodeHistory()

        let netTotal: Double? = {
            guard let rx = snapshot.netRxBytesPerSec, let tx = snapshot.netTxBytesPerSec else { return nil }
            return rx + tx
        }()
        let diskTotal: Double? = {
            guard let r = snapshot.diskReadBytesPerSec, let w = snapshot.diskWriteBytesPerSec else { return nil }
            return r + w
        }()

        let sample = HistorySample(
            timestamp: snapshot.collectedAt,
            status: snapshot.status,
            cpuPercent: snapshot.cpuUsagePercent,
            ioWaitPercent: snapshot.ioWaitPercent,
            memPercent: snapshot.memUsedPercent,
            netBytesPerSec: netTotal,
            diskBytesPerSec: diskTotal
        )
        entry.samples.append(sample)
        if entry.samples.count > maxSamplesPerNode {
            entry.samples.removeFirst(entry.samples.count - maxSamplesPerNode)
        }

        // Record notable state transitions as events
        if let prev = previous, prev.status != snapshot.status {
            entry.events.insert(
                HistoryEvent(
                    timestamp: snapshot.collectedAt,
                    severity: snapshot.status.isReachable ? "info" : "warning",
                    message: "Status changed: \(prev.status.label) → \(snapshot.status.label)"
                ),
                at: 0
            )
        }
        let prevUnhealthy = Set(previous?.docker.containers.filter(\.isUnhealthy).map(\.name) ?? [])
        let nowUnhealthy = Set(snapshot.docker.containers.filter(\.isUnhealthy).map(\.name))
        for newlyUnhealthy in nowUnhealthy.subtracting(prevUnhealthy) {
            entry.events.insert(
                HistoryEvent(
                    timestamp: snapshot.collectedAt,
                    severity: "warning",
                    message: "Docker container \(newlyUnhealthy) became unhealthy/restarting"
                ),
                at: 0
            )
        }

        if entry.events.count > maxEventsPerNode {
            entry.events = Array(entry.events.prefix(maxEventsPerNode))
        }

        historyByHost[snapshot.hostID] = entry
        persist()
    }

    private func persist() {
        if let data = try? TolerantJSON.encoder().encode(historyByHost) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }
}

// MARK: - Widget snapshot (App Group, minimal)

public final class WidgetSnapshotStore: @unchecked Sendable {
    private let directory: URL?
    private let readOnly: Bool

    /// `directory` nil means no shared container (unsigned build): writes are skipped, reads return nil.
    public init(directory: URL? = ClearViewContainer.sharedDirectory()) {
        self.directory = directory
        self.readOnly = false
    }

    private init(readingFrom directory: URL?) {
        self.directory = directory
        self.readOnly = true
    }

    /// The widget's store: reads the snapshot, never creates the folder or writes anything.
    public static func reader(directory: URL? = ClearViewContainer.sharedDirectory(create: false)) -> WidgetSnapshotStore {
        WidgetSnapshotStore(readingFrom: directory)
    }

    /// False for unsigned builds: there is no App Group folder to read or write.
    public var hasSharedFolder: Bool { directory != nil }

    private var fileURL: URL? { directory?.appendingPathComponent("widget_snapshot.json") }

    public func write(_ snapshot: WidgetSnapshot) {
        guard !readOnly, let fileURL, let data = try? TolerantJSON.encoder().encode(snapshot) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }

    public func read() -> WidgetSnapshot? {
        guard let fileURL,
              let data = try? Data(contentsOf: fileURL),
              let decoded = try? TolerantJSON.decoder().decode(WidgetSnapshot.self, from: data),
              decoded.schemaVersion == WidgetSnapshot.currentSchemaVersion
        else { return nil }
        return decoded
    }
}

/// History and the widget snapshot hold numbers read from servers. A NaN or infinity must not stop every later
/// save (JSONEncoder refuses non-finite values by default), so they are written as strings.
enum TolerantJSON {
    private static let strategyStrings = ("inf", "-inf", "nan")

    static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.nonConformingFloatEncodingStrategy = .convertToString(
            positiveInfinity: strategyStrings.0, negativeInfinity: strategyStrings.1, nan: strategyStrings.2)
        return encoder
    }

    static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.nonConformingFloatDecodingStrategy = .convertFromString(
            positiveInfinity: strategyStrings.0, negativeInfinity: strategyStrings.1, nan: strategyStrings.2)
        return decoder
    }
}
