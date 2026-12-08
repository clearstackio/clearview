@preconcurrency import Citadel
import CryptoKit
import Foundation
import NIO
@preconcurrency import NIOSSH
import Testing
@testable import ClearViewCore

// A server reached through a jump host (OpenSSH ProxyJump, one hop). See docs/signin-privacy.md, "Jump host".

@Suite("Jump host: ~/.ssh/config through ssh -G")
struct JumpHostConfigTests {
    @Test("ssh -G applies Host *, Include and ProxyJump; hosts ClearView cannot use are left out")
    func importsResolvedHosts() throws {
        let dir = try tempDirectory("sshconfig")
        defer { try? FileManager.default.removeItem(at: dir) }
        for name in ["id_web", "id_jump", "id_admin"] {
            try Data("key".utf8).write(to: dir.appendingPathComponent(name))
            try Data("ssh-ed25519 AAAA test".utf8).write(to: dir.appendingPathComponent(name + ".pub"))
        }
        try """
        Host extra
            HostName 192.0.2.30
        """.write(to: dir.appendingPathComponent("more.conf"), atomically: true, encoding: .utf8)
        let config = dir.appendingPathComponent("config")
        try """
        Include \(dir.path)/more.conf
        Match host bastion user admin
            IdentityFile \(dir.path)/id_admin
        Host web-01
            HostName 192.0.2.10
            Port 2222
            IdentityFile \(dir.path)/id_web
        Host app-01
            HostName 192.0.2.12
            ProxyJump bastion
        Host bastion
            HostName bastion.example.net
            User jumper
            IdentityFile \(dir.path)/id_jump
        Host direct-jump
            HostName 192.0.2.13
            ProxyJump admin@bastion:2200
        Host edge-02
            ProxyJump bastion,app-01
        Host legacy
            ProxyCommand nc %h %p
        Host *.example.net !skip
            Port 22
        Host *
            User ops
        """.write(to: config, atomically: true, encoding: .utf8)

        #expect(SSHConfigImporter.aliases(configURL: config, home: dir)
                == ["extra", "web-01", "app-01", "bastion", "direct-jump", "edge-02", "legacy"])

        let hosts = SSHConfigImporter.importHosts(configURL: config, home: dir)
        #expect(hosts.map(\.alias) == ["extra", "web-01", "app-01", "bastion", "direct-jump"])

        let web = try #require(hosts.first { $0.alias == "web-01" })
        #expect(web.hostname == "192.0.2.10" && web.port == 2222 && web.username == "ops") // User from Host *
        #expect(web.identityFile == dir.appendingPathComponent("id_web").path)
        #expect(web.jump == nil)

        let app = try #require(hosts.first { $0.alias == "app-01" })
        #expect(app.hostname == "192.0.2.12" && app.username == "ops")
        #expect(app.jump == ImportedJump(hostname: "bastion.example.net", port: 22, username: "jumper",
                                         identityFile: dir.appendingPathComponent("id_jump").path))

        // A user and port written in ProxyJump win over the jump alias's own.
        let direct = try #require(hosts.first { $0.alias == "direct-jump" })
        #expect(direct.jump?.username == "admin" && direct.jump?.port == 2200 && direct.jump?.hostname == "bastion.example.net")
        // ssh -G resolved the jump host as admin, so `Match user admin` chose its key.
        #expect(direct.jump?.identityFile == dir.appendingPathComponent("id_admin").path)

        #expect(hosts.first { $0.alias == "extra" }?.hostname == "192.0.2.30")
    }

    @Test("ProxyJump specs: one hop only, with optional user and port")
    func jumpSpecs() {
        #expect(SSHConfigImporter.parseJumpSpec("bastion")! == (nil, "bastion", nil))
        #expect(SSHConfigImporter.parseJumpSpec("ops@bastion.example.net:2200")! == ("ops", "bastion.example.net", 2200))
        #expect(SSHConfigImporter.parseJumpSpec("ssh://ops@192.0.2.5")! == ("ops", "192.0.2.5", nil))
        #expect(SSHConfigImporter.parseJumpSpec("[2001:db8::1]:22")! == (nil, "2001:db8::1", 22))
        #expect(SSHConfigImporter.parseJumpSpec("a,b") == nil)
        #expect(SSHConfigImporter.parseJumpSpec("-oProxyCommand=x") == nil)
        #expect(SSHConfigImporter.parseJumpSpec("bastion:99999") == nil)
    }
}

@Suite("Jump host: saving")
struct JumpHostSavingTests {
    private let jumpEndpoint = HostEndpoint(host: "bastion.example.net", port: 22)

    private func draft() -> HostConfig {
        HostConfig(displayName: "app", hostname: "192.0.2.12", username: "ops", signIn: .clearViewKey,
                   jump: JumpHost(hostname: "bastion.example.net", username: "jumper"))
    }

    @Test("A jump host's pin comes only from a confirmation for that jump host, compare-and-set")
    func jumpPinOnlyFromConfirmation() throws {
        var forged = draft()
        forged.jump?.hostKeyPin = HostKeyPin(endpoint: jumpEndpoint, fingerprint: "SHA256:forged")
        #expect(try HostConfigStore.applying(forged, confirming: [], to: [])[0].jump?.hostKeyPin == nil)

        let jumpKey = HostKeyObservation(endpoint: jumpEndpoint, fingerprint: "SHA256:jump", role: .jump)
        let serverKey = HostKeyObservation(endpoint: HostEndpoint(host: "192.0.2.12", port: 22), fingerprint: "SHA256:srv")
        let saved = try HostConfigStore.applying(draft(), confirming: [jumpKey, serverKey], to: [])[0]
        #expect(saved.jump?.confirmedFingerprint == "SHA256:jump")
        #expect(saved.confirmedFingerprint == "SHA256:srv")

        // Two confirmations for one hop, a jump confirmation for another jump host, or for a server without one.
        #expect(throws: HostCommitError.observationForOtherServer) {
            try HostConfigStore.applying(draft(), confirming: [jumpKey, jumpKey], to: [])
        }
        let otherJump = HostKeyObservation(endpoint: HostEndpoint(host: "other.example.net", port: 22), fingerprint: "SHA256:x", role: .jump)
        #expect(throws: HostCommitError.observationForOtherServer) { try HostConfigStore.applying(draft(), confirming: [otherJump], to: []) }
        var noJump = draft()
        noJump.jump = nil
        #expect(throws: HostCommitError.observationForOtherServer) { try HostConfigStore.applying(noJump, confirming: [jumpKey], to: []) }

        // Edits keep the saved jump pin; a confirmation made before it existed is stale; a rotation replaces it.
        var renamed = saved
        renamed.displayName = "app renamed"
        #expect(try HostConfigStore.applying(renamed, editing: saved, confirming: [], to: [saved])[0].jump?.confirmedFingerprint == "SHA256:jump")
        #expect(throws: HostCommitError.staleConfirmation) {
            try HostConfigStore.applying(saved, editing: saved, confirming: [jumpKey], to: [saved])
        }
        let rotation = HostKeyObservation(endpoint: jumpEndpoint, fingerprint: "SHA256:new", replacing: "SHA256:jump", role: .jump)
        #expect(try HostConfigStore.applying(saved, editing: saved, confirming: [rotation], to: [saved])[0].jump?.confirmedFingerprint == "SHA256:new")

        // A new jump address leaves the old pin unused.
        var moved = saved
        moved.jump?.hostname = "bastion-2.example.net"
        #expect(try HostConfigStore.applying(moved, editing: saved, confirming: [], to: [saved])[0].jump?.confirmedFingerprint == nil)
    }

    @Test("Duplicating keeps the jump host and its pin, not the server's pin; overlay state follows the first hop")
    func duplicateAndOverlay() {
        var host = draft()
        host.hostKeyPin = HostKeyPin(endpoint: host.endpoint, fingerprint: "SHA256:srv")
        host.jump?.hostKeyPin = HostKeyPin(endpoint: jumpEndpoint, fingerprint: "SHA256:jump")
        let copy = host.duplicated()
        #expect(copy.hostKeyPin == nil)
        #expect(copy.jump?.confirmedFingerprint == "SHA256:jump")

        host.jump?.hostname = "bastion.example.ts.net"
        #expect(host.overlayKind != .standard)
        #expect(host.connectionString == "ops@192.0.2.12:22 via jumper@bastion.example.ts.net")
    }

    @Test("Saving a duplicate keeps the stored jump pin for the same jump host only, never the draft's")
    func duplicateKeepsStoredJumpPin() throws {
        var source = draft()
        source.jump?.hostKeyPin = HostKeyPin(endpoint: jumpEndpoint, fingerprint: "SHA256:jump")
        let stored = [source]

        let copy = source.duplicated()
        let saved = try HostConfigStore.applying(copy, duplicating: source, confirming: [], to: stored)
        #expect(saved.last?.jump?.confirmedFingerprint == "SHA256:jump")

        // A copy pointed at another jump host, or one that names no source, gets no pin.
        var moved = copy
        moved.jump?.hostname = "bastion-2.example.net"
        #expect(try HostConfigStore.applying(moved, duplicating: source, confirming: [], to: stored).last?.jump?.hostKeyPin == nil)
        #expect(try HostConfigStore.applying(copy, confirming: [], to: stored).last?.jump?.hostKeyPin == nil)

        // The pin comes from the stored source: a forged pin in the draft is replaced by it.
        var forged = copy
        forged.jump?.hostKeyPin = HostKeyPin(endpoint: jumpEndpoint, fingerprint: "SHA256:forged")
        #expect(try HostConfigStore.applying(forged, duplicating: source, confirming: [], to: stored).last?.jump?.confirmedFingerprint == "SHA256:jump")

        // The source's jump key was confirmed again after the copy's window opened: the copy was tested against
        // the old pin, so saving refuses instead of taking the new one unchecked.
        var reconfirmed = source
        reconfirmed.jump?.hostKeyPin = HostKeyPin(endpoint: jumpEndpoint, fingerprint: "SHA256:rotated")
        #expect(throws: HostCommitError.staleEdit) {
            try HostConfigStore.applying(copy, duplicating: source, confirming: [], to: [reconfirmed])
        }
        // A source that moved from this jump host to another, keeping the old pin: a copy pointed back at the old
        // jump host starts from no pin, in the test (the same baseline) and in the save.
        var movedSource = source
        movedSource.jump?.hostname = "bastion-2.example.net"
        var backToOld = movedSource.duplicated()
        backToOld.jump?.hostname = "bastion.example.net"
        #expect(HostConfigStore.jumpPinBaseline(for: backToOld.jump!, editing: nil, duplicating: movedSource) == nil)
        #expect(try HostConfigStore.applying(backToOld, duplicating: movedSource, confirming: [], to: [movedSource]).last?.jump?.hostKeyPin == nil)
        #expect(HostConfigStore.jumpPinBaseline(for: copy.jump!, editing: nil, duplicating: source)?.fingerprint == "SHA256:jump")

        // A rotation confirmed in the copy's window replaces the pin it was tested against.
        let rotation = HostKeyObservation(endpoint: jumpEndpoint, fingerprint: "SHA256:new", replacing: "SHA256:jump", role: .jump)
        #expect(try HostConfigStore.applying(copy, duplicating: source, confirming: [rotation], to: stored).last?.jump?.confirmedFingerprint == "SHA256:new")
    }

    @Test("A port outside 1 to 65535 is refused, for the server and the jump host")
    func invalidPortsRefused() {
        #expect(HostEndpoint.port(from: " 2222 ") == 2222)
        #expect(HostEndpoint.port(from: "0") == nil)
        #expect(HostEndpoint.port(from: "65536") == nil)
        #expect(HostEndpoint.port(from: "22a") == nil)
        #expect(HostEndpoint.port(from: "") == nil)

        var server = draft()
        server.port = 0
        #expect(throws: HostCommitError.invalidPort) { try HostConfigStore.applying(server, confirming: [], to: []) }
        var jump = draft()
        jump.jump?.port = 70_000
        #expect(throws: HostCommitError.invalidPort) { try HostConfigStore.applying(jump, confirming: [], to: []) }
    }

    @Test("A new address, port, user or jump host is a new destination; a new name is not")
    func sameDestination() {
        let host = draft()
        var renamed = host
        renamed.displayName = "renamed"
        renamed.group = "Other"
        #expect(renamed.sameDestination(as: host))
        let changes: [(inout HostConfig) -> Void] = [
            { $0.hostname = "192.0.2.99" }, { $0.port = 2222 }, { $0.username = "root" },
            { $0.jump?.hostname = "bastion-2.example.net" }, { $0.jump?.username = "other" }, { $0.jump = nil },
        ]
        for change in changes.indices {
            var moved = host
            changes[change](&moved)
            #expect(!moved.sameDestination(as: host))
        }
    }

    @Test("The key files a server uses include its jump host's, once")
    func keyFilePaths() {
        var host = draft()
        host.signIn = .sshKeyFile(path: "~/.ssh/id_ed25519")
        #expect(host.keyFilePaths == ["~/.ssh/id_ed25519"]) // jump host signs in the same way
        host.jump?.signIn = .sshKeyFile(path: "~/.ssh/bastion")
        #expect(host.keyFilePaths == ["~/.ssh/id_ed25519", "~/.ssh/bastion"])
        host.signIn = .clearViewKey
        #expect(host.keyFilePaths == ["~/.ssh/bastion"])
        host.jump = nil
        #expect(host.keyFilePaths.isEmpty)
    }

    @Test("A connection test goes through the jump host")
    func testCarriesJump() async throws {
        actor Recorder: SSHTransport {
            var seen: [HostConfig] = []
            func execute(command: String, on host: HostConfig, timeout: TimeInterval, fence: ConnectionFences.Stamp?) async throws -> SSHProbeResult {
                seen.append(host)
                throw SSHTransportError.timeout
            }
            func disconnect(hostID: UUID) async {}
            func disconnectAll() async {}
        }
        let dir = try tempDirectory("jumptest")
        defer { try? FileManager.default.removeItem(at: dir) }
        let recorder = Recorder()
        let poller = NodePoller(transport: recorder, historyStore: HistoryRingStore(baseDirectory: dir))
        _ = await poller.testConnection(host: draft())
        #expect(await recorder.seen.first?.jump == draft().jump)
    }

    @Test("An abandoned connection test sends nothing after its fence is bumped")
    func abandonedTestStops() async throws {
        /// Answers the OS question, then bumps the test's fence as if the sheet closed, then records later commands.
        actor Abandoning: SSHTransport {
            let fences: ConnectionFences
            var commands = 0
            init(fences: ConnectionFences) { self.fences = fences }
            func execute(command: String, on host: HostConfig, timeout: TimeInterval, fence: ConnectionFences.Stamp?) async throws -> SSHProbeResult {
                commands += 1
                guard fence == fences.current(host.id) else { throw SSHTransportError.superseded }
                fences.bump(host.id)
                return SSHProbeResult(output: "OS:Linux", latencyMs: 1)
            }
            func disconnect(hostID: UUID) async {}
            func disconnectAll() async {}
        }
        let dir = try tempDirectory("abandoned")
        defer { try? FileManager.default.removeItem(at: dir) }
        let fences = ConnectionFences()
        let transport = Abandoning(fences: fences)
        let poller = NodePoller(transport: transport, historyStore: HistoryRingStore(baseDirectory: dir), fences: fences)
        let result = await poller.testConnection(host: draft(), testID: UUID())
        #expect(await transport.commands == 1) // the OS question only; capability and probe scripts never went out
        #expect(result.snapshot.status.isReachable == false)

        // Cancelled before the poller ran: the caller's stamp is already stale, so not even the first command goes.
        let testID = UUID()
        let stamp = fences.current(testID)
        fences.bump(testID)
        _ = await poller.testConnection(host: draft(), testID: testID, stamp: stamp)
        #expect(await transport.commands == 1)
    }
}

// MARK: - Two real SSH servers, in process

private func startServer(key: NIOSSHPrivateKey, auth: RecordingAuth) async throws -> (SSHServer, Int) {
    for _ in 0..<5 {
        let port = Int.random(in: 20_000...60_000)
        if let server = try? await SSHServer.host(host: "127.0.0.1", port: port, hostKeys: [key], authenticationDelegate: auth) {
            return (server, port)
        }
    }
    throw SSHTransportError.connectionFailed("could not start a local SSH server")
}

/// What an OpenSSH jump host does for `direct-tcpip`: connects to the requested address and copies bytes both
/// ways. Citadel's server already turns the channel into plain bytes (its own forwarding delegate does that a
/// second time and traps).
private struct LocalForwarder: DirectTCPIPDelegate {
    func initializeDirectTCPIPChannel(_ channel: Channel, request: SSHChannelType.DirectTCPIP, context: SSHContext) -> EventLoopFuture<Void> {
        ClientBootstrap(group: channel.eventLoop)
            .connect(host: request.targetHost, port: request.targetPort)
            .flatMap { remote in
                channel.pipeline.addHandler(SSHToRemote(remote: remote)).flatMap {
                    remote.pipeline.addHandler(RemoteToSSH(ssh: channel))
                }
            }
    }
}

private final class SSHToRemote: ChannelInboundHandler, @unchecked Sendable {
    typealias InboundIn = ByteBuffer
    let remote: Channel
    init(remote: Channel) { self.remote = remote }
    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        remote.writeAndFlush(unwrapInboundIn(data), promise: nil)
    }
    func channelInactive(context: ChannelHandlerContext) { remote.close(promise: nil) }
}

private final class RemoteToSSH: ChannelInboundHandler, @unchecked Sendable {
    typealias InboundIn = ByteBuffer
    let ssh: Channel
    init(ssh: Channel) { self.ssh = ssh }
    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        ssh.writeAndFlush(unwrapInboundIn(data), promise: nil)
    }
    func channelInactive(context: ChannelHandlerContext) { ssh.close(promise: nil) }
}

/// A TCP listener that accepts and never speaks SSH: the server behind the jump host hangs.
private final class SilentListener: ChannelInboundHandler, @unchecked Sendable {
    typealias InboundIn = ByteBuffer
    private let lock = NSLock()
    private var _accepted = 0, _closed = 0
    private(set) var port = 0
    private var channel: Channel?
    var accepted: Int { lock.withLock { _accepted } }
    var closed: Int { lock.withLock { _closed } }

    func start() async throws {
        let bootstrap = ServerBootstrap(group: MultiThreadedEventLoopGroup.singleton)
            .childChannelInitializer { [self] child in child.pipeline.addHandler(Tracker(owner: self)) }
        let bound = try await bootstrap.bind(host: "127.0.0.1", port: 0).get()
        channel = bound
        port = bound.localAddress?.port ?? 0
    }

    func stop() async { try? await channel?.close() }

    private final class Tracker: ChannelInboundHandler, @unchecked Sendable {
        typealias InboundIn = ByteBuffer
        let owner: SilentListener
        init(owner: SilentListener) { self.owner = owner }
        func channelActive(context: ChannelHandlerContext) { owner.lock.withLock { owner._accepted += 1 } }
        func channelInactive(context: ChannelHandlerContext) { owner.lock.withLock { owner._closed += 1 } }
    }
}

private func waitUntil(_ seconds: Double, _ condition: () -> Bool) async throws -> Bool {
    let end = Date().addingTimeInterval(seconds)
    while Date() < end {
        if condition() { return true }
        try await Task.sleep(for: .milliseconds(20))
    }
    return condition()
}

@Suite("Jump host: handshake", .serialized)
struct JumpHostHandshakeTests {
    @Test("Each hop's key is checked before signing in to it; commands run only on the server")
    func throughJumpHost() async throws {
        let dir = try tempDirectory("jump")
        defer { try? FileManager.default.removeItem(at: dir) }

        // Different keys for the two hops.
        let serverUser = SSHKeyGenerator.generateEd25519(comment: "server")
        let jumpUser = SSHKeyGenerator.generateEd25519(comment: "jump")
        let serverKeyPath = dir.appendingPathComponent("id_server").path
        let jumpKeyPath = dir.appendingPathComponent("id_jump").path
        try serverUser.privateKeyPEM.write(toFile: serverKeyPath, atomically: true, encoding: .utf8)
        try jumpUser.privateKeyPEM.write(toFile: jumpKeyPath, atomically: true, encoding: .utf8)

        let targetHostKey = makeHostKey(), jumpHostKey = makeHostKey()
        let targetAuth = RecordingAuth(allowed: try NIOSSHPublicKey(openSSHPublicKey: serverUser.publicKeyOpenSSH))
        let jumpAuth = RecordingAuth(allowed: try NIOSSHPublicKey(openSSHPublicKey: jumpUser.publicKeyOpenSSH))
        let targetExec = RecordingExec(), jumpExec = RecordingExec()

        let (target, targetPort) = try await startServer(key: targetHostKey.key, auth: targetAuth)
        target.enableExec(withDelegate: targetExec)
        let (jumpServer, jumpPort) = try await startServer(key: jumpHostKey.key, auth: jumpAuth)
        jumpServer.enableExec(withDelegate: jumpExec)
        jumpServer.enableDirectTCPIP(withDelegate: LocalForwarder())

        let fences = ConnectionFences()
        let pool = CitadelSSHConnectionPool(
            passphrases: PassphraseCache(),
            clearViewKey: ClearViewKeyStore(baseDirectory: dir, useSecureEnclave: false),
            knownHostsURL: dir.appendingPathComponent("known_hosts"),
            fences: fences
        )
        var host = HostConfig(displayName: "app", hostname: "127.0.0.1", port: targetPort, username: "ops",
                              signIn: .sshKeyFile(path: serverKeyPath),
                              jump: JumpHost(hostname: "127.0.0.1", port: jumpPort, username: "jumper",
                                             signIn: .sshKeyFile(path: jumpKeyPath)))

        // 1. Unknown jump host key: refused before any sign-in; the server hears nothing.
        do {
            _ = try await pool.execute(command: "uptime", on: host, timeout: 5)
            Issue.record("expected the jump host's key to be refused")
        } catch SSHTransportError.hostKeyNotTrusted(let observation) {
            #expect(observation.role == .jump)
            #expect(observation.endpoint == host.jump?.endpoint)
            #expect(observation.fingerprint == jumpHostKey.fingerprint)
        }
        #expect(jumpAuth.requests == 0 && targetAuth.requests == 0)

        // 2. Jump host trusted: signs in there, then the server's own key is unknown: no sign-in to the server.
        let jumpEndpoint = HostEndpoint(host: "127.0.0.1", port: jumpPort)
        host.jump?.hostKeyPin = HostKeyPin(endpoint: jumpEndpoint, fingerprint: jumpHostKey.fingerprint)
        do {
            _ = try await pool.execute(command: "uptime", on: host, timeout: 5)
            Issue.record("expected the server's key to be refused")
        } catch SSHTransportError.hostKeyNotTrusted(let observation) {
            #expect(observation.role == .server)
            #expect(observation.fingerprint == targetHostKey.fingerprint)
        }
        #expect(jumpAuth.requests > 0)
        #expect(targetAuth.requests == 0)

        // 3. Both trusted: the command runs on the server, never on the jump host. The session is reused.
        host.hostKeyPin = HostKeyPin(endpoint: host.endpoint, fingerprint: targetHostKey.fingerprint)
        _ = try await pool.execute(command: "uptime", on: host, timeout: 5)
        _ = try await pool.execute(command: "uptime", on: host, timeout: 5)
        #expect(targetExec.commands == ["uptime", "uptime"])
        #expect(jumpExec.commands.isEmpty)

        // 4. After a change both hops sign in again, with fresh sign-in offers.
        let jumpSignIns = jumpAuth.requests, serverSignIns = targetAuth.requests
        fences.bump(host.id)
        _ = try await pool.execute(command: "uptime", on: host, timeout: 5)
        #expect(jumpAuth.requests > jumpSignIns && targetAuth.requests > serverSignIns)
        #expect(targetExec.commands.count == 3)
        await pool.disconnectAll()

        // 5. A change while signing in to the jump host: the server's address is never sent on, nothing runs.
        jumpAuth.delay = .milliseconds(400)
        let before = jumpAuth.requests, serverBefore = targetAuth.requests
        let pending = Task { [host] in try await pool.execute(command: "late", on: host, timeout: 5) }
        while jumpAuth.requests == before { try await Task.sleep(for: .milliseconds(10)) }
        fences.bump(host.id)
        do {
            _ = try await pending.value
            Issue.record("expected the connection to be superseded")
        } catch SSHTransportError.superseded {
        }
        #expect(targetAuth.requests == serverBefore)
        #expect(!targetExec.commands.contains("late"))
        jumpAuth.delay = .zero

        // 6. The jump host's key is swapped: refused before sign-in, as a changed key.
        try await jumpServer.close()
        let impostorKey = makeHostKey(), impostorAuth = RecordingAuth(allowed: try NIOSSHPublicKey(openSSHPublicKey: jumpUser.publicKeyOpenSSH))
        let impostor = try await SSHServer.host(host: "127.0.0.1", port: jumpPort, hostKeys: [impostorKey.key], authenticationDelegate: impostorAuth)
        impostor.enableDirectTCPIP(withDelegate: LocalForwarder())
        await pool.disconnectAll()
        do {
            _ = try await pool.execute(command: "uptime", on: host, timeout: 5)
            Issue.record("expected the swapped jump key to be refused")
        } catch SSHTransportError.hostKeyNotTrusted(let observation) {
            #expect(observation.role == .jump)
            #expect(observation.replacing == jumpHostKey.fingerprint)
        }
        #expect(impostorAuth.requests == 0)
        #expect(targetExec.commands.count == 3)
        await pool.disconnectAll()
        try? await impostor.close()
        try? await target.close()
    }

    @Test("A server that hangs behind the jump host: timeout and cancel both close the jump connection")
    func hangingServerClosesJump() async throws {
        let dir = try tempDirectory("jumphang")
        defer { try? FileManager.default.removeItem(at: dir) }
        let user = SSHKeyGenerator.generateEd25519(comment: "jump")
        let keyPath = dir.appendingPathComponent("id_jump").path
        try user.privateKeyPEM.write(toFile: keyPath, atomically: true, encoding: .utf8)
        let jumpHostKey = makeHostKey()
        let jumpAuth = RecordingAuth(allowed: try NIOSSHPublicKey(openSSHPublicKey: user.publicKeyOpenSSH))
        let (jumpServer, jumpPort) = try await startServer(key: jumpHostKey.key, auth: jumpAuth)
        jumpServer.enableDirectTCPIP(withDelegate: LocalForwarder())
        let silent = SilentListener()
        try await silent.start()

        let pool = CitadelSSHConnectionPool(
            passphrases: PassphraseCache(),
            clearViewKey: ClearViewKeyStore(baseDirectory: dir, useSecureEnclave: false),
            knownHostsURL: dir.appendingPathComponent("known_hosts")
        )
        let host = HostConfig(displayName: "hangs", hostname: "127.0.0.1", port: silent.port, username: "ops",
                              signIn: .sshKeyFile(path: keyPath),
                              jump: JumpHost(hostname: "127.0.0.1", port: jumpPort, username: "jumper",
                                             hostKeyPin: HostKeyPin(endpoint: HostEndpoint(host: "127.0.0.1", port: jumpPort),
                                                                    fingerprint: jumpHostKey.fingerprint)))

        // Timeout during the second hop.
        await #expect(throws: SSHTransportError.timeout) {
            _ = try await pool.execute(command: "uptime", on: host, timeout: 1.5)
        }
        #expect(silent.accepted == 1)
        #expect(try await waitUntil(2) { silent.closed == 1 }) // the jump connection (and its channel) closed

        // Cancelled during the second hop: returns at once and closes the jump connection too.
        let started = Date()
        let pending = Task { [host] in try await pool.execute(command: "uptime", on: host, timeout: 10) }
        #expect(try await waitUntil(3) { silent.accepted == 2 })
        pending.cancel()
        await #expect(throws: CancellationError.self) { _ = try await pending.value }
        #expect(Date().timeIntervalSince(started) < 5)
        #expect(try await waitUntil(2) { silent.closed == 2 })

        await silent.stop()
        try? await jumpServer.close()
    }

    @Test("A jump host listed as @revoked in known_hosts is refused, whatever was confirmed")
    func revokedJumpHost() async throws {
        let dir = try tempDirectory("jumprevoked")
        defer { try? FileManager.default.removeItem(at: dir) }
        let user = SSHKeyGenerator.generateEd25519(comment: "jump")
        let keyPath = dir.appendingPathComponent("id_jump").path
        try user.privateKeyPEM.write(toFile: keyPath, atomically: true, encoding: .utf8)
        let jumpHostKey = makeHostKey()
        let jumpAuth = RecordingAuth(allowed: try NIOSSHPublicKey(openSSHPublicKey: user.publicKeyOpenSSH))
        let (jumpServer, jumpPort) = try await startServer(key: jumpHostKey.key, auth: jumpAuth)
        let knownHosts = dir.appendingPathComponent("known_hosts")
        try "@revoked [127.0.0.1]:\(jumpPort) \(jumpHostKey.line)\n".write(to: knownHosts, atomically: true, encoding: .utf8)
        let pool = CitadelSSHConnectionPool(passphrases: PassphraseCache(),
                                            clearViewKey: ClearViewKeyStore(baseDirectory: dir, useSecureEnclave: false),
                                            knownHostsURL: knownHosts)
        let jumpEndpoint = HostEndpoint(host: "127.0.0.1", port: jumpPort)
        let host = HostConfig(displayName: "app", hostname: "192.0.2.12", username: "ops", signIn: .sshKeyFile(path: keyPath),
                              jump: JumpHost(hostname: "127.0.0.1", port: jumpPort, username: "jumper",
                                             hostKeyPin: HostKeyPin(endpoint: jumpEndpoint, fingerprint: jumpHostKey.fingerprint)))
        do {
            _ = try await pool.execute(command: "uptime", on: host, timeout: 5)
            Issue.record("expected the revoked jump key to be refused")
        } catch SSHTransportError.hostKeyRefused {
        }
        #expect(jumpAuth.requests == 0)
        try? await jumpServer.close()
    }
}
