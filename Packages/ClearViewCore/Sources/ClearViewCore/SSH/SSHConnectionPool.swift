@preconcurrency import Citadel
import CryptoKit
import Foundation
import NIO
@preconcurrency import NIOSSH

private struct SendableBox<T>: @unchecked Sendable {
    let value: T
}

// MARK: - Transport protocol and errors

public enum SSHTransportError: Error, LocalizedError, Sendable, Equatable {
    case timeout
    /// The server's key is not trusted yet. The person can confirm this observation.
    case hostKeyNotTrusted(HostKeyObservation)
    /// The server's key is refused outright (revoked, or differs from ~/.ssh/known_hosts).
    case hostKeyRefused(String)
    case signIn(SignInError)
    case authenticationFailed(String)
    case connectionFailed(String)
    /// The host's settings changed while this connection was being made; its result is not used.
    case superseded

    public var errorDescription: String? {
        switch self {
        case .timeout:
            return "SSH connection timed out"
        case .hostKeyNotTrusted(let observation):
            return observation.replacing == nil
                ? "New server key for \(observation.endpoint). Confirm it to connect."
                : "The server key for \(observation.endpoint) changed. Confirm the new key only if you expected this."
        case .hostKeyRefused(let reason):
            return reason
        case .signIn(let error):
            return error.localizedDescription
        case .authenticationFailed(let detail):
            return "SSH sign-in failed: \(detail)"
        case .connectionFailed(let detail):
            return detail
        case .superseded:
            return "Settings changed while connecting"
        }
    }
}

public struct SSHProbeResult: Sendable {
    public let output: String
    public let latencyMs: Int

    public init(output: String, latencyMs: Int) {
        self.output = output
        self.latencyMs = latencyMs
    }
}

public protocol SSHTransport: Sendable {
    /// Runs `command` only if `fence` (taken when the work started) is still current; nil means "now".
    func execute(command: String, on host: HostConfig, timeout: TimeInterval, fence: ConnectionFences.Stamp?) async throws -> SSHProbeResult
    func disconnect(hostID: UUID) async
    func disconnectAll() async
}

extension SSHTransport {
    public func execute(command: String, on host: HostConfig, timeout: TimeInterval) async throws -> SSHProbeResult {
        try await execute(command: command, on: host, timeout: timeout, fence: nil)
    }
}

// MARK: - Fences: a connection started before a change is never used

/// Per-host revisions plus an epoch for "everything", shared by the app, the poller and the pool. The app bumps
/// them synchronously when it changes a host (or everything); work stamped before that is refused wherever it
/// is: at the host-key check during key exchange, after sign-in, before each command and after it.
public final class ConnectionFences: @unchecked Sendable {
    public typealias Stamp = [Int]

    private let lock = NSLock()
    private var epoch = 0
    private var revisions: [UUID: Int] = [:]

    public init() {}

    public func current(_ id: UUID) -> Stamp { lock.withLock { [epoch, revisions[id, default: 0]] } }
    public func bump(_ id: UUID) { lock.withLock { revisions[id, default: 0] += 1 } }
    public func bumpAll() { lock.withLock { epoch += 1 } }
}

// MARK: - Host key check (runs during key exchange, before user authentication)

/// Checks one hop's key: the server's, or the jump host's, each against its own endpoint and its own pin.
private final class HostKeyCheck: NIOSSHClientServerAuthenticationDelegate, @unchecked Sendable {
    private let endpoint: HostEndpoint
    private let confirmed: String?
    private let role: HostKeyRole
    private let knownHostsURL: URL
    private let isCurrent: @Sendable () -> Bool
    private let lock = NSLock()
    private var failure: SSHTransportError?

    init(endpoint: HostEndpoint, confirmed: String?, role: HostKeyRole, knownHostsURL: URL,
         isCurrent: @escaping @Sendable () -> Bool) {
        self.endpoint = endpoint
        self.confirmed = confirmed
        self.role = role
        self.knownHostsURL = knownHostsURL
        self.isCurrent = isCurrent
    }

    var capturedFailure: SSHTransportError? { lock.withLock { failure } }

    func validateHostKey(hostKey: NIOSSHPublicKey, validationCompletePromise: EventLoopPromise<Void>) {
        guard isCurrent() else {
            fail(.superseded, validationCompletePromise)
            return
        }
        var buffer = ByteBufferAllocator().buffer(capacity: 256)
        _ = hostKey.write(to: &buffer)
        let fingerprint = HostKeyFingerprint.sha256(ofKeyBlob: Data(buffer.readableBytesView))
        let decision = HostTrust.decide(
            endpoint: endpoint,
            fingerprint: fingerprint,
            confirmed: confirmed,
            knownHosts: KnownHostsFile.load(from: knownHostsURL)
        )
        switch decision {
        case .trusted:
            validationCompletePromise.succeed(())
        case .needsConfirmation(let observation):
            fail(.hostKeyNotTrusted(observation.for(role)), validationCompletePromise)
        case .refused(let reason):
            fail(.hostKeyRefused(reason), validationCompletePromise)
        }
    }

    private func fail(_ error: SSHTransportError, _ promise: EventLoopPromise<Void>) {
        lock.withLock { failure = error }
        promise.fail(error)
    }
}

// MARK: - Offering one key (used for the Secure Enclave key)

private final class OneKeyOffer: NIOSSHClientUserAuthenticationDelegate, @unchecked Sendable {
    private let username: String
    private let key: NIOSSHPrivateKey
    private let lock = NSLock()
    private var offered = false

    init(username: String, key: NIOSSHPrivateKey) {
        self.username = username
        self.key = key
    }

    func nextAuthenticationType(
        availableMethods: NIOSSHAvailableUserAuthenticationMethods,
        nextChallengePromise: EventLoopPromise<NIOSSHUserAuthenticationOffer?>
    ) {
        let first = lock.withLock { () -> Bool in
            defer { offered = true }
            return !offered
        }
        guard first, availableMethods.contains(.publicKey) else {
            nextChallengePromise.succeed(nil)
            return
        }
        nextChallengePromise.succeed(NIOSSHUserAuthenticationOffer(
            username: username,
            serviceName: "",
            offer: .privateKey(.init(privateKey: key))
        ))
    }
}

// MARK: - Owning the connections of one attempt

/// Holds every connection an attempt opens until the attempt hands them over. Once abandoned (failure, timeout,
/// cancellation), it closes what it holds and closes anything that still arrives.
private final class ConnectionAttempt: @unchecked Sendable {
    private let lock = NSLock()
    private var clients: [SSHClient] = []
    private var abandoned = false
    private var signedInToJump = false

    var didSignInToJump: Bool { lock.withLock { signedInToJump } }
    func jumpSignedIn() { lock.withLock { signedInToJump = true } }

    func keep(_ client: SSHClient) async throws {
        let late = lock.withLock { () -> Bool in
            if abandoned { return true }
            clients.append(client)
            return false
        }
        if late {
            try? await client.close()
            throw SSHTransportError.superseded
        }
    }

    func abandon() async {
        let open = lock.withLock { () -> [SSHClient] in
            abandoned = true
            defer { clients.removeAll() }
            return clients
        }
        for client in open.reversed() { try? await client.close() }
    }
}

// MARK: - Persistent Citadel pool

/// One persistent `SSHClient` per host; each poll runs a lightweight `exec` channel on it.
/// Every host has a revision: `disconnect` bumps it, and a connection made under an older revision is never used.
public actor CitadelSSHConnectionPool: SSHTransport {

    /// A signed-in connection to a server, and to the jump host it goes through, if any.
    private struct Connection: @unchecked Sendable {
        let client: SSHClient
        let jump: SSHClient?

        var isConnected: Bool { client.isConnected && (jump?.isConnected ?? true) }

        /// The server first: its connection runs inside the jump host's.
        func close() async {
            try? await client.close()
            if let jump { try? await jump.close() }
        }
    }

    private struct PooledSession {
        let connection: Connection
        let configHash: Int
        /// The fence stamp it signed in under; a session from before a change is never reused.
        let stamp: ConnectionFences.Stamp
    }

    private let passphrases: PassphraseCache
    private let clearViewKey: ClearViewKeyStore
    private let knownHostsURL: URL
    private var sessions: [UUID: PooledSession] = [:]
    /// Unlocked key files, in memory only, so a slow bcrypt unlock happens once per file version.
    private var unlockedKeys: [String: (modified: Date, key: Curve25519.Signing.PrivateKey)] = [:]
    private let fences: ConnectionFences

    public init(
        passphrases: PassphraseCache,
        clearViewKey: ClearViewKeyStore,
        knownHostsURL: URL = SSHPaths.sshDirectory.appendingPathComponent("known_hosts"),
        fences: ConnectionFences = ConnectionFences()
    ) {
        self.fences = fences
        self.passphrases = passphrases
        self.clearViewKey = clearViewKey
        self.knownHostsURL = knownHostsURL
    }

    public func execute(command: String, on host: HostConfig, timeout: TimeInterval, fence: ConnectionFences.Stamp?) async throws -> SSHProbeResult {
        try Task.checkCancellation()
        guard timeout > 0.05 else { throw SSHTransportError.timeout }
        let start = ContinuousClock.now
        let deadline = start.advanced(by: .seconds(timeout))
        // known_hosts is part of the session's identity: after it changes (for example a new @revoked line) the
        // pooled session is closed and the next connection checks the host key again.
        var identity = Hasher()
        identity.combine(Self.connectionHash(for: host))
        identity.combine(Self.contentDigest(of: knownHostsURL))
        let configHash = identity.finalize()
        let revision = fence ?? fences.current(host.id)
        guard fences.current(host.id) == revision else { throw SSHTransportError.superseded }

        if let existing = sessions[host.id], existing.configHash != configHash || existing.stamp != revision || !existing.connection.isConnected {
            await closeAndRemove(hostID: host.id)
        }

        let client: SendableBox<SSHClient>
        if let existing = sessions[host.id] {
            client = SendableBox(value: existing.connection.client)
        } else {
            let connection = try await connect(host, revision: revision, deadline: deadline)
            // Fence: the host may have changed while we were connecting.
            guard fences.current(host.id) == revision else {
                await connection.close()
                throw SSHTransportError.superseded
            }
            // Another command for this host may have stored a session while this one was connecting. A still-valid
            // one is kept (it may be running a command) and the new connection is closed. Otherwise the new one
            // takes its place in a single step, with no suspension in between, and the old one is closed after.
            if let other = sessions[host.id], other.configHash == configHash, other.stamp == revision,
               other.connection.isConnected {
                await connection.close()
                client = SendableBox(value: other.connection.client)
            } else {
                let replaced = sessions.updateValue(
                    PooledSession(connection: connection, configHash: configHash, stamp: revision), forKey: host.id)
                client = SendableBox(value: connection.client)
                if let replaced { await replaced.connection.close() }
            }
        }
        guard fences.current(host.id) == revision else { throw SSHTransportError.superseded }

        let remaining = Self.remainingSeconds(until: deadline)
        guard remaining > 0.1 else { throw SSHTransportError.timeout }
        do {
            let fences = self.fences, id = host.id
            let output = try await runWithTimeout(remaining) {
                // Last check, right before the command goes out.
                guard fences.current(id) == revision else { throw SSHTransportError.superseded }
                // Both streams count against one budget; past it the read stops and the connection is closed below.
                return try await BoundedOutput.collect(try await client.value.executeCommandStream(command))
            }
            guard fences.current(host.id) == revision else { throw SSHTransportError.superseded }
            return SSHProbeResult(output: output, latencyMs: Self.elapsedMilliseconds(since: start))
        } catch is CancellationError {
            await closeAndRemove(hostID: host.id, ifUsing: client.value)
            throw CancellationError()
        } catch is BoundedOutput.TooLarge {
            await closeAndRemove(hostID: host.id, ifUsing: client.value)
            // Also when a newer session replaced it in the pool: this connection must stop sending now.
            try? await client.value.close()
            throw SSHTransportError.connectionFailed("The server sent more output than ClearView reads; the connection was closed.")
        } catch {
            await closeAndRemove(hostID: host.id, ifUsing: client.value)
            if let transportError = error as? SSHTransportError { throw transportError }
            throw SSHTransportError.connectionFailed(String(describing: error))
        }
    }

    /// Signs in to the server, through its jump host when it has one. Every connection made here belongs to this
    /// attempt until it is returned: a failure, timeout, cancellation or fence change closes what was opened, and a
    /// connection that only finishes after the attempt gave up is closed when it arrives.
    /// One deadline covers unlocking both keys (bcrypt can take a second) and signing in to both hops.
    private func connect(_ host: HostConfig, revision: [Int], deadline: ContinuousClock.Instant) async throws -> Connection {
        guard Self.remainingSeconds(until: deadline) > 0.2 else { throw SSHTransportError.timeout }
        let fences = self.fences, id = host.id
        let isCurrent: @Sendable () -> Bool = { fences.current(id) == revision }

        // Keys first, each raced against the same deadline (an uncached bcrypt unlock can take seconds); the fence is
        // checked after each, and an unlock that finishes late only fills the cache for the next poll.
        func offer(_ signIn: SignInMethod, _ username: String) async throws -> @Sendable () -> SSHAuthenticationMethod {
            let remaining = Self.remainingSeconds(until: deadline)
            let made = try await withTimeout(remaining) { try await self.signInOffer(signIn, username: username) }
            guard isCurrent() else { throw SSHTransportError.superseded }
            return made
        }
        let serverOffer = try await offer(host.signIn, host.username)
        var jumpOffer: (@Sendable () -> SSHAuthenticationMethod)?
        if let jump = host.jump { jumpOffer = try await offer(jump.signIn ?? host.signIn, jump.username) }
        let remaining = Self.remainingSeconds(until: deadline)
        guard remaining > 0.2 else { throw SSHTransportError.timeout }

        let serverCheck = HostKeyCheck(endpoint: host.endpoint, confirmed: host.confirmedFingerprint, role: .server,
                                       knownHostsURL: knownHostsURL, isCurrent: isCurrent)
        var serverSettings = SSHClientSettings(
            host: host.hostname,
            port: host.port,
            authenticationMethod: serverOffer,
            hostKeyValidator: .custom(serverCheck)
        )
        serverSettings.algorithms = OpenSSHAESGCM.algorithms
        serverSettings.connectTimeout = .nanoseconds(Int64(remaining * 1_000_000_000))

        var jumpCheck: HostKeyCheck?
        var jumpSettings: SSHClientSettings?
        if let jump = host.jump, let jumpOffer {
            let check = HostKeyCheck(endpoint: jump.endpoint, confirmed: jump.confirmedFingerprint, role: .jump,
                                     knownHostsURL: knownHostsURL, isCurrent: isCurrent)
            var settings = SSHClientSettings(
                host: jump.hostname,
                port: jump.port,
                authenticationMethod: jumpOffer,
                hostKeyValidator: .custom(check)
            )
            settings.algorithms = OpenSSHAESGCM.algorithms
            settings.connectTimeout = .nanoseconds(Int64(remaining * 1_000_000_000))
            jumpCheck = check
            jumpSettings = settings
        }

        let attempt = ConnectionAttempt()
        let server = SendableBox(value: serverSettings), first = SendableBox(value: jumpSettings)
        do {
            return try await runWithTimeout(remaining) {
                guard let jumpSettings = first.value else {
                    let client = try await SSHClient.connect(to: server.value)
                    try await attempt.keep(client)
                    return Connection(client: client, jump: nil)
                }
                let jumpClient = try await SSHClient.connect(to: jumpSettings)
                try await attempt.keep(jumpClient)
                attempt.jumpSignedIn()
                // The server's address goes to the jump host only while this work is still current.
                guard isCurrent() else { throw SSHTransportError.superseded }
                let client = try await jumpClient.jump(to: server.value)
                try await attempt.keep(client)
                return Connection(client: client, jump: jumpClient)
            }
        } catch {
            await attempt.abandon()
            if error is CancellationError { throw CancellationError() }
            if let failure = jumpCheck?.capturedFailure ?? serverCheck.capturedFailure { throw failure }
            if let transportError = error as? SSHTransportError { throw transportError }
            let description = String(describing: error)
            let atJump = host.jump != nil && !attempt.didSignInToJump
            if description.localizedCaseInsensitiveContains("allAuthenticationOptionsFailed") {
                throw SSHTransportError.authenticationFailed(atJump
                    ? "the jump host did not accept the key. Add its public key to ~/.ssh/authorized_keys on the jump host."
                    : "the server did not accept the key. Add its public key to ~/.ssh/authorized_keys on the server.")
            }
            throw SSHTransportError.connectionFailed(atJump ? "Jump host: \(description)" : description)
        }
    }

    /// A sign-in offer for one hop. Citadel may ask for the offer more than once, and the ClearView key's offer
    /// remembers that it was made, so every call returns a new one.
    private func signInOffer(_ signIn: SignInMethod, username: String) async throws -> @Sendable () -> SSHAuthenticationMethod {
        do {
            switch signIn {
            case .sshKeyFile(let path):
                guard !path.isEmpty else { throw SignInError.notChosen }
                let file = SSHPaths.expand(path)
                let modified = Self.modificationDate(of: URL(fileURLWithPath: file))
                let key: Curve25519.Signing.PrivateKey
                // Keyed by the file a symlink points to, so retargeting the link is a different key.
                let cacheKey = URL(fileURLWithPath: file).resolvingSymlinksInPath().path
                if let cached = unlockedKeys[cacheKey], cached.modified == modified {
                    key = cached.key
                } else {
                    let passphrase = await passphrases.passphrase(for: path)
                    do {
                        // bcrypt can take a second: unlock off the pool, so other servers are not held up.
                        key = try await Task.detached { try SSHKeyFile.loadEd25519(path: file, passphrase: passphrase) }.value
                        if let modified { unlockedKeys[cacheKey] = (modified, key) }
                    } catch SignInError.wrongPassphrase(let p) {
                        await passphrases.forget(path)
                        throw SignInError.wrongPassphrase(path: p)
                    }
                }
                let box = SendableBox(value: key)
                return { .ed25519(username: username, privateKey: box.value) }
            case .clearViewKey:
                let key = SendableBox(value: try clearViewKey.load())
                return { .custom(OneKeyOffer(username: username, key: key.value)) }
            }
        } catch let error as SignInError {
            throw SSHTransportError.signIn(error)
        }
    }

    public func disconnect(hostID: UUID) async {
        fences.bump(hostID)
        await closeAndRemove(hostID: hostID)
    }

    public func disconnectAll() async {
        fences.bumpAll()
        unlockedKeys.removeAll()
        let all = sessions.values
        sessions.removeAll() // nothing can reuse a session while the others are closing
        for session in all { await session.connection.close() }
    }

    private func closeAndRemove(hostID: UUID) async {
        if let session = sessions.removeValue(forKey: hostID) {
            await session.connection.close()
        }
    }

    /// Closes the pooled session only if it is still the one this command used: a newer poll may already have
    /// replaced it, and an older poll's failure must not close the newer session.
    private func closeAndRemove(hostID: UUID, ifUsing client: SSHClient) async {
        guard let session = sessions[hostID], session.connection.client === client else { return }
        await closeAndRemove(hostID: hostID)
    }

    /// What known_hosts holds, as a digest of its bytes: a revocation that keeps the file's date (a managed copy put
    /// in place with its old timestamp) still closes pooled sessions. As in `KnownHostsFile.load`, only "no such
    /// file" counts as absent; any other read error (no permission on the file or its folder) is its own state,
    /// so going from one to the other closes them too.
    private static func contentDigest(of url: URL) -> String {
        do {
            let data = try Data(contentsOf: url)
            return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return "absent"
        } catch {
            return "unreadable"
        }
    }

    /// The modification date of the file a path finally points to (symlinks followed).
    private static func modificationDate(of url: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.resolvingSymlinksInPath().path))?[.modificationDate] as? Date
    }

    private static func connectionHash(for host: HostConfig) -> Int {
        var hasher = Hasher()
        hasher.combine(host.endpoint)
        hasher.combine(host.username)
        hasher.combine(host.signIn)
        hasher.combine(host.confirmedFingerprint)
        hasher.combine(host.jump?.endpoint)
        hasher.combine(host.jump?.username)
        hasher.combine(host.jump?.signIn)
        hasher.combine(host.jump?.confirmedFingerprint)
        return hasher.finalize()
    }

    private static func remainingSeconds(until deadline: ContinuousClock.Instant) -> TimeInterval {
        let duration = ContinuousClock.now.duration(to: deadline)
        return Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1_000_000_000_000_000_000.0
    }

    private static func elapsedMilliseconds(since start: ContinuousClock.Instant) -> Int {
        let duration = start.duration(to: .now)
        let ms = Double(duration.components.seconds) * 1000.0
            + Double(duration.components.attoseconds) / 1_000_000_000_000_000.0
        return max(1, Int(ms.rounded()))
    }

    private func runWithTimeout<T: Sendable>(
        _ seconds: TimeInterval,
        operation: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        try await withTimeout(seconds, operation: operation)
    }
}
