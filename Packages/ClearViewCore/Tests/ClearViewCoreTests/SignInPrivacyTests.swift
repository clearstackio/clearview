@preconcurrency import Citadel
import CryptoKit
import Foundation
import NIO
@preconcurrency import NIOSSH
import Testing
@testable import ClearViewCore

// Functional tests for docs/signin-privacy.md. No UI tests.

func tempDirectory(_ name: String) throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("clearview-\(name)-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

/// A fresh Ed25519 host key as a known_hosts key field ("ssh-ed25519 AAAA…") and its fingerprint.
func makeHostKey() -> (key: NIOSSHPrivateKey, line: String, fingerprint: String) {
    let key = NIOSSHPrivateKey(ed25519Key: Curve25519.Signing.PrivateKey())
    let line = String(openSSHPublicKey: key.publicKey)
    let blob = Data(base64Encoded: String(line.split(separator: " ")[1]))!
    return (key, line, HostKeyFingerprint.sha256(ofKeyBlob: blob))
}

private func hashedName(_ name: String, salt: Data) -> String {
    let mac = HMAC<Insecure.SHA1>.authenticationCode(for: Data(name.utf8), using: SymmetricKey(data: salt))
    return "|1|\(salt.base64EncodedString())|\(Data(mac).base64EncodedString())"
}

private let web = HostEndpoint(host: "web-01.example.net", port: 22)

@Suite("known_hosts and trust")
struct TrustTests {
    @Test("Plain, [host]:port and hashed names are trusted for the matching key only")
    func knownHostsNames() {
        let a = makeHostKey(), b = makeHostKey()
        let file = KnownHostsFile(contents: """
        # comment
        web-01.example.net,192.0.2.10 \(a.line)
        [db-01.example.net]:2222 \(a.line)
        \(hashedName("192.0.2.20", salt: Data((0..<20).map { UInt8($0) }))) \(b.line)
        """)
        #expect(file.answer(for: web, fingerprint: a.fingerprint) == .trusted)
        #expect(file.answer(for: HostEndpoint(host: "192.0.2.10", port: 22), fingerprint: a.fingerprint) == .trusted)
        #expect(file.answer(for: HostEndpoint(host: "db-01.example.net", port: 2222), fingerprint: a.fingerprint) == .trusted)
        #expect(file.answer(for: HostEndpoint(host: "db-01.example.net", port: 22), fingerprint: a.fingerprint) == .unknown)
        #expect(file.answer(for: HostEndpoint(host: "192.0.2.20", port: 22), fingerprint: b.fingerprint) == .trusted)
        #expect(file.answer(for: web, fingerprint: b.fingerprint) == .differentKey)
    }

    @Test("An exact key match wins over other keys listed for the same host")
    func severalKeysForOneHost() {
        let a = makeHostKey(), b = makeHostKey()
        let file = KnownHostsFile(contents: "web-01.example.net \(a.line)\nweb-01.example.net \(b.line)\n")
        #expect(file.answer(for: web, fingerprint: b.fingerprint) == .trusted)
    }

    @Test("Wildcards and negations match as in OpenSSH")
    func wildcardsAndNegation() {
        let a = makeHostKey()
        let file = KnownHostsFile(contents: "*.example.net,!db-0?.example.net \(a.line)\n")
        #expect(file.answer(for: web, fingerprint: a.fingerprint) == .trusted)
        #expect(file.answer(for: HostEndpoint(host: "db-01.example.net", port: 22), fingerprint: a.fingerprint) == .unknown)
        #expect(file.answer(for: HostEndpoint(host: "web-01.example.org", port: 22), fingerprint: a.fingerprint) == .unknown)
    }

    @Test("A wildcard @revoked entry refuses the key even when ClearView has it pinned")
    func revocationBeatsPin() {
        let a = makeHostKey()
        let file = KnownHostsFile(contents: "@revoked * \(a.line)\n")
        let decision = HostTrust.decide(endpoint: web, fingerprint: a.fingerprint, confirmed: a.fingerprint, knownHosts: file)
        guard case .refused = decision else { Issue.record("expected refused, got \(decision)"); return }
    }

    @Test("A matching @cert-authority entry refuses instead of looking like first contact")
    func certAuthorityRefuses() {
        let a = makeHostKey(), ca = makeHostKey()
        let file = KnownHostsFile(contents: "@cert-authority *.example.net \(ca.line)\n")
        let decision = HostTrust.decide(endpoint: web, fingerprint: a.fingerprint, confirmed: nil, knownHosts: file)
        guard case .refused = decision else { Issue.record("expected refused, got \(decision)"); return }
    }

    @Test("An unreadable known_hosts refuses; a missing one is empty")
    func unreadableKnownHosts() throws {
        let dir = try tempDirectory("kh")
        defer { try? FileManager.default.removeItem(at: dir) }
        #expect(KnownHostsFile.load(from: dir.appendingPathComponent("missing")).readError == nil)
        // A directory where the file should be cannot be read as text.
        let unreadable = KnownHostsFile.load(from: dir)
        #expect(unreadable.readError != nil)
        let a = makeHostKey()
        guard case .refused = HostTrust.decide(endpoint: web, fingerprint: a.fingerprint, confirmed: nil, knownHosts: unreadable) else {
            Issue.record("expected refused"); return
        }
    }

    @Test("Pin match is trusted; a changed key needs confirmation and names the old key")
    func pinnedDecisions() {
        let a = makeHostKey(), b = makeHostKey()
        let empty = KnownHostsFile(contents: "")
        #expect(HostTrust.decide(endpoint: web, fingerprint: a.fingerprint, confirmed: a.fingerprint, knownHosts: empty) == .trusted)
        #expect(HostTrust.decide(endpoint: web, fingerprint: b.fingerprint, confirmed: a.fingerprint, knownHosts: empty)
            == .needsConfirmation(HostKeyObservation(endpoint: web, fingerprint: b.fingerprint, replacing: a.fingerprint)))
    }

    @Test("A pin stops counting when the address or port changes")
    func pinIsBoundToEndpoint() {
        var host = HostConfig(displayName: "web", hostname: "Web-01.example.net", username: "ops",
                              hostKeyPin: HostKeyPin(endpoint: web, fingerprint: "SHA256:x"))
        #expect(host.confirmedFingerprint == "SHA256:x")
        host.port = 2222
        #expect(host.confirmedFingerprint == nil)
        host.port = 22
        host.hostname = "web-02.example.net"
        #expect(host.confirmedFingerprint == nil)
    }
}

@Suite("Saving servers")
struct SavingTests {
    private let observed = HostKeyObservation(endpoint: web, fingerprint: "SHA256:new")

    private func draft(id: UUID = UUID()) -> HostConfig {
        HostConfig(id: id, displayName: "web", hostname: "web-01.example.net", username: "ops", signIn: .clearViewKey)
    }

    @Test("A draft cannot bring its own pin; a confirmation can")
    func draftCannotInventPin() throws {
        var forged = draft()
        forged.hostKeyPin = HostKeyPin(endpoint: web, fingerprint: "SHA256:forged")
        #expect(try HostConfigStore.applying(forged, confirming: [], to: [])[0].hostKeyPin == nil)
        #expect(try HostConfigStore.applying(forged, confirming: [observed], to: [])[0].confirmedFingerprint == "SHA256:new")
    }

    @Test("Confirming is compare-and-set on the endpoint and the key it replaces")
    func compareAndSet() throws {
        let other = HostKeyObservation(endpoint: HostEndpoint(host: "web-02.example.net", port: 22), fingerprint: "SHA256:new")
        #expect(throws: HostCommitError.observationForOtherServer) { try HostConfigStore.applying(draft(), confirming: [other], to: []) }

        var stored = draft()
        stored.hostKeyPin = HostKeyPin(endpoint: web, fingerprint: "SHA256:old")
        // A confirmation made when the record had no pin is stale once it has one.
        #expect(throws: HostCommitError.staleConfirmation) {
            try HostConfigStore.applying(stored, editing: stored, confirming: [observed], to: [stored])
        }
        let rotation = HostKeyObservation(endpoint: web, fingerprint: "SHA256:new", replacing: "SHA256:old")
        #expect(try HostConfigStore.applying(stored, editing: stored, confirming: [rotation], to: [stored])[0].confirmedFingerprint == "SHA256:new")

        // Moved to another address (keeping the old pin), then back after the old address rotated its key: the
        // rotation replaces the saved pin for that address, the same baseline the connection test used.
        var moved = stored
        moved.hostname = "web-02.example.net"
        var back = moved
        back.hostname = web.host
        #expect(back.confirmedFingerprint == "SHA256:old") // what a test of this draft checks against
        #expect(try HostConfigStore.applying(back, editing: moved, confirming: [rotation], to: [moved])[0].confirmedFingerprint == "SHA256:new")
        #expect(throws: HostCommitError.staleConfirmation) {
            try HostConfigStore.applying(back, editing: moved, confirming: [observed], to: [moved])
        }
    }

    @Test("An edit started before a newer change is refused, so it cannot switch agents back on")
    func staleEditRefused() throws {
        var opened = draft()
        opened.collectAgents = true
        var current = opened
        current.collectAgents = false // switched off in Settings while the edit window was open
        var edit = opened
        edit.displayName = "web renamed"
        #expect(throws: HostCommitError.staleEdit) { try HostConfigStore.applying(edit, editing: opened, confirming: [], to: [current]) }
        #expect(throws: HostCommitError.staleEdit) { try HostConfigStore.applying(edit, confirming: [], to: [current]) }
        #expect(try HostConfigStore.applying(edit, editing: current, confirming: [], to: [current])[0].displayName == "web renamed")
    }

    @Test("A failed write changes nothing on disk")
    func failedWriteChangesNothing() throws {
        let dir = try tempDirectory("hosts")
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("hosts.json")
        try Data("{broken".utf8).write(to: file)
        let store = HostConfigStore(baseDirectory: dir)
        #expect(store.load().isEmpty)
        #expect(throws: HostConfigStoreError.self) { try store.commit(draft(), confirming: [observed], to: []) }
        #expect(try Data(contentsOf: file) == Data("{broken".utf8))
    }

    @Test("A real write failure is reported and leaves the old file")
    func realWriteFailure() throws {
        let dir = try tempDirectory("readonly")
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
            try? FileManager.default.removeItem(at: dir)
        }
        let store = HostConfigStore(baseDirectory: dir)
        #expect(store.load().isEmpty)
        try store.save([draft()])
        let before = try Data(contentsOf: dir.appendingPathComponent("hosts.json"))
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: dir.path)
        do {
            try store.save([draft(), draft()])
            Issue.record("expected the write to fail")
        } catch HostConfigStoreError.writeFailed {
        }
        #expect(try Data(contentsOf: dir.appendingPathComponent("hosts.json")) == before)
    }

    @Test("An unknown schema or repeated ids refuse to load and to overwrite")
    func refusesUnknownSchemaAndDuplicates() throws {
        let id = UUID()
        let host = try String(data: JSONEncoder().encode(draft(id: id)), encoding: .utf8)!
        for (contents, expected) in [
            (#"{"schemaVersion":2,"hosts":[]}"#, HostConfigStoreError.unknownSchema(2)),
            (#"{"schemaVersion":1,"hosts":[\#(host),\#(host)]}"#, HostConfigStoreError.duplicateIDs)
        ] {
            let dir = try tempDirectory("refuse")
            defer { try? FileManager.default.removeItem(at: dir) }
            try Data(contents.utf8).write(to: dir.appendingPathComponent("hosts.json"))
            let store = HostConfigStore(baseDirectory: dir)
            #expect(store.load().isEmpty)
            #expect(store.loadFailure == expected)
            #expect(throws: HostConfigStoreError.self) { try store.save([]) }
        }
    }

    @Test("Duplicating a server keeps settings but not the pin or the agent opt-in")
    func duplicate() {
        var original = draft()
        original.collectAgents = true
        original.hostKeyPin = HostKeyPin(endpoint: web, fingerprint: "SHA256:x")
        let copy = original.duplicated()
        #expect(copy.id != original.id)
        #expect(copy.displayName == "web copy")
        #expect(copy.signIn == original.signIn && copy.username == original.username && copy.port == original.port)
        #expect(copy.hostKeyPin == nil)
        #expect(!copy.collectAgents)
    }
}

@Suite("Keys")
struct KeyTests {
    private func sshKeygen(_ args: [String]) throws -> Bool {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/ssh-keygen")
        p.arguments = args + ["-q"]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try p.run()
        p.waitUntilExit()
        return p.terminationStatus == 0
    }

    @Test("A plain Ed25519 file loads, and the public key comes from the signing key")
    func plainKeyFile() throws {
        let dir = try tempDirectory("keys")
        defer { try? FileManager.default.removeItem(at: dir) }
        let pair = SSHKeyGenerator.generateEd25519(comment: "x")
        let path = dir.appendingPathComponent("id_ed25519").path
        try pair.privateKeyPEM.write(toFile: path, atomically: true, encoding: .utf8)
        let key = try SSHKeyFile.loadEd25519(path: path)
        #expect(SSHPublicKey.openSSH(key, comment: "x") == pair.publicKeyOpenSSH)
    }

    @Test("A passphrase-protected file asks, refuses a wrong passphrase, and opens with the right one")
    func encryptedKeyFile() throws {
        let dir = try tempDirectory("keys")
        defer { try? FileManager.default.removeItem(at: dir) }
        let path = dir.appendingPathComponent("id_ed25519").path
        try #require(try sshKeygen(["-t", "ed25519", "-N", "correct horse", "-f", path]))
        #expect(throws: SignInError.passphraseNeeded(path: path)) { try SSHKeyFile.loadEd25519(path: path) }
        #expect(throws: SignInError.wrongPassphrase(path: path)) { try SSHKeyFile.loadEd25519(path: path, passphrase: "wrong") }
        let key = try SSHKeyFile.loadEd25519(path: path, passphrase: "correct horse")
        let pub = try String(contentsOfFile: path + ".pub", encoding: .utf8)
        #expect(pub.hasPrefix(String(openSSHPublicKey: NIOSSHPrivateKey(ed25519Key: key).publicKey)))
    }

    @Test("Keys locked with many bcrypt rounds (ssh-keygen -a 100) open; a wrong passphrase is still refused")
    func manyRounds() throws {
        let dir = try tempDirectory("keys")
        defer { try? FileManager.default.removeItem(at: dir) }
        let path = dir.appendingPathComponent("id_ed25519").path
        try #require(try sshKeygen(["-t", "ed25519", "-a", "100", "-N", "pw", "-f", path]))
        #expect(throws: SignInError.wrongPassphrase(path: path)) { try SSHKeyFile.loadEd25519(path: path, passphrase: "nope") }
        let key = try SSHKeyFile.loadEd25519(path: path, passphrase: "pw")
        let pub = try String(contentsOfFile: path + ".pub", encoding: .utf8)
        #expect(pub.hasPrefix(String(openSSHPublicKey: NIOSSHPrivateKey(ed25519Key: key).publicKey)))

        let aes128 = dir.appendingPathComponent("id_aes128").path
        try #require(try sshKeygen(["-t", "ed25519", "-Z", "aes128-ctr", "-N", "pw", "-f", aes128]))
        _ = try SSHKeyFile.loadEd25519(path: aes128, passphrase: "pw")
    }

    @Test("RSA keys and other ciphers are refused with their own message, not 'wrong passphrase'")
    func refusedKeys() throws {
        let dir = try tempDirectory("keys")
        defer { try? FileManager.default.removeItem(at: dir) }
        let rsa = dir.appendingPathComponent("id_rsa").path
        let gcm = dir.appendingPathComponent("id_gcm").path
        try #require(try sshKeygen(["-t", "rsa", "-b", "2048", "-N", "", "-f", rsa]))
        try #require(try sshKeygen(["-t", "ed25519", "-Z", "aes256-gcm@openssh.com", "-N", "pw", "-f", gcm]))
        for (path, phrase) in [(rsa, nil as String?), (gcm, "pw")] {
            do {
                _ = try SSHKeyFile.loadEd25519(path: path, passphrase: phrase)
                Issue.record("expected refusal for \(path)")
            } catch SignInError.unsupportedKey {
            } catch {
                Issue.record("wrong error \(error)")
            }
        }
    }

    @Test("ClearView's file key: created 0600 in the private folder, never silently replaced, replaced on request")
    func clearViewFileKey() throws {
        let dir = try tempDirectory("cvkey")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = ClearViewKeyStore(baseDirectory: dir, useSecureEnclave: false)
        #expect(store.existingKind == nil)
        let first = try store.create()
        #expect(store.existingKind == .file)
        #expect(try store.publicKey() == first)
        let attrs = try FileManager.default.attributesOfItem(atPath: dir.appendingPathComponent("clearview_key.ed25519").path)
        #expect((attrs[.posixPermissions] as? NSNumber)?.intValue == 0o600)
        #expect(throws: SignInError.self) { try store.create() }
        let second = try store.create(replacing: true)
        #expect(second != first)
        #expect(try store.publicKey() == second)
    }

    @Test("ClearView's file key is refused when it is a symlink or readable by others")
    func clearViewKeySubstitution() throws {
        let dir = try tempDirectory("cvsub")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = ClearViewKeyStore(baseDirectory: dir, useSecureEnclave: false)
        _ = try store.create()
        let keyFile = dir.appendingPathComponent("clearview_key.ed25519")
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: keyFile.path)
        #expect(throws: (any Error).self) { try store.load() }
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: keyFile.path)
        _ = try store.load()

        // Someone swaps in a symlink to a key of their choosing.
        let planted = dir.appendingPathComponent("planted")
        try SSHKeyGenerator.generateEd25519(comment: "x").privateKeyPEM.write(to: planted, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: planted.path)
        try FileManager.default.removeItem(at: keyFile)
        try FileManager.default.createSymbolicLink(at: keyFile, withDestinationURL: planted)
        #expect(throws: (any Error).self) { try store.load() }
        // And a new key is never written through it.
        #expect(throws: (any Error).self) { try store.create() }

        // A FIFO at the path is refused instead of hanging the read.
        try FileManager.default.removeItem(at: keyFile)
        #expect(mkfifo(keyFile.path, 0o600) == 0)
        #expect(throws: (any Error).self) { try store.load() }
    }

    @Test("Passphrases are remembered per key path, in memory, and can be forgotten")
    func passphraseCache() async {
        let cache = PassphraseCache()
        await cache.remember("pw", for: "/tmp/a")
        #expect(await cache.passphrase(for: "/tmp/a") == "pw")
        #expect(await cache.passphrase(for: "/tmp/b") == nil)
        await cache.forget("/tmp/a")
        #expect(await cache.passphrase(for: "/tmp/a") == nil)
    }
}

@Suite("Privacy")
struct PrivacyTests {
    private let caps = HostCapabilities(hasDocker: true, hasPortProbe: true, agentHarnesses: [.claudeCode, .codex])

    @Test("The widget's store reads the app's snapshot and never creates or writes anything")
    func widgetReaderIsReadOnly() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cv-widget-\(UUID().uuidString)")
        let missing = dir.appendingPathComponent("not-made")
        let snapshot = WidgetSnapshot(rows: [.init(id: UUID(), name: "web", status: .online, cpuPercent: 1,
                                                   memPercent: 2, diskPercent: 3, runningContainers: 0)])
        WidgetSnapshotStore.reader(directory: missing).write(snapshot)
        #expect(!FileManager.default.fileExists(atPath: missing.path))

        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let reader = WidgetSnapshotStore.reader(directory: dir)
        #expect(reader.read() == nil)
        reader.write(snapshot)
        #expect(reader.read() == nil)
        WidgetSnapshotStore(directory: dir).write(snapshot)
        #expect(reader.read()?.rows.map(\.name) == ["web"])
    }

    @Test("With agents off, discovery and probe scripts carry no agent or MCP lines")
    func scriptsWithAgentsOff() {
        let off = EcosystemTelemetry.discoverCapabilitiesCommand(includeAgents: false)
        #expect(!off.contains(".claude/projects") && !off.contains("agent:"))
        #expect(EcosystemTelemetry.discoverCapabilitiesCommand(includeAgents: true).contains("agent:claudeCode"))

        for darwin in [true, false] {
            let blocks = EcosystemTelemetry.probeBlocks(for: caps, isDarwin: darwin, includeAgents: false)
            #expect(!blocks.contains("@@AGENTS") && !blocks.contains("@@MCP") && !blocks.contains("mcpServers"))
        }
        let linux = TelemetryCommand.probe(includeDockerStats: true, includeAgents: false, capabilities: caps)
        #expect(!linux.contains("@@AGENTS") && !linux.contains("@@MCP"))
        #expect(TelemetryCommand.probe(includeDockerStats: true, includeAgents: true, capabilities: caps).contains("@@MCP"))
    }

    @Test("MCP lines keep only name, transport and status; anything else is dropped")
    func mcpKeepsNoEndpoint() {
        let items = EcosystemTelemetry.parseMCPs([
            "MCPITEM\tClaude Code\tpaper\thttp\thttps://user:pass@example.net/x\t29979",
            "MCPITEM\tClaude Code\tdb\tstdio\tAPI_KEY=secret uvx\t",
            "MCPITEM\tClaude Code\tweird\tftp\t\t"
        ], ports: [DevPortItem(port: 29979, process: "paper")], agentRawLines: [])
        #expect(items.map(\.name).sorted() == ["db", "paper"])
        #expect(items.first { $0.name == "paper" }?.isRunning == true)
        let encoded = String(data: try! JSONEncoder().encode(items), encoding: .utf8)!
        #expect(!encoded.contains("secret") && !encoded.contains("pass") && !encoded.contains("uvx"))
    }

    /// Records commands; on the first one, runs `onFirstCommand` (used to switch agents off mid-poll).
    actor RecordingTransport: SSHTransport {
        var commands: [String] = []
        var onFirstCommand: (@Sendable () async -> Void)?

        init(onFirstCommand: (@Sendable () async -> Void)? = nil) { self.onFirstCommand = onFirstCommand }

        func execute(command: String, on host: HostConfig, timeout: TimeInterval, fence: ConnectionFences.Stamp?) async throws -> SSHProbeResult {
            commands.append(command)
            if commands.count == 1, let hook = onFirstCommand { await hook() }
            if command == MetricsAdapterRegistry.detectCommand { return SSHProbeResult(output: "Linux", latencyMs: 1) }
            return SSHProbeResult(output: "", latencyMs: 1)
        }
        func disconnect(hostID: UUID) async {}
        func disconnectAll() async {}
        func setHook(_ hook: @escaping @Sendable () async -> Void) { onFirstCommand = hook }
    }

    @Test("The agents setting is read when each command is built, and an opt-out drops the poll's results")
    func optOutDuringPoll() async throws {
        let dir = try tempDirectory("poll")
        defer { try? FileManager.default.removeItem(at: dir) }
        let transport = RecordingTransport()
        let switches = AgentSwitches(), fences = ConnectionFences()
        let poller = NodePoller(transport: transport, historyStore: HistoryRingStore(baseDirectory: dir), agents: switches, fences: fences)
        let host = HostConfig(displayName: "web", hostname: "192.0.2.10", username: "ops", signIn: .clearViewKey, collectAgents: true)
        switches.set(true, for: host.id)
        // What the app does on opt-out, synchronously: flip the switch and fence the host.
        await transport.setHook {
            switches.set(false, for: host.id)
            fences.bump(host.id)
        }

        let results = await poller.pollAll(hosts: [host], force: true)
        let commands = await transport.commands
        #expect(commands.count >= 1) // after the opt-out the poll may send nothing more at all
        #expect(commands.dropFirst().allSatisfy { !$0.contains("agent:") && !$0.contains("@@AGENTS") && !$0.contains("@@MCP") })
        #expect(results[host.id] == nil)
    }

    @Test("This Mac reads no agent or MCP files once agents are off")
    func thisMacOptOut() throws {
        let home = try tempDirectory("home")
        defer { try? FileManager.default.removeItem(at: home) }
        try Data(#"{"mcpServers":{"paper":{"type":"http","url":"http://127.0.0.1:29979/mcp"}}}"#.utf8)
            .write(to: home.appendingPathComponent(".claude.json"))
        let host = HostConfig.makeLocalhost(collectAgents: true)
        let caps = HostCapabilities(agentHarnesses: [.claudeCode])
        let on = LocalMacMetricsCollector.collect(host: host, previous: nil, capabilities: caps, includeAgents: { true },
                                                  skipLocalSubprocess: true, homeDirectoryOverride: home)
        #expect(on.mcpServers.map(\.name) == ["paper"])
        let off = LocalMacMetricsCollector.collect(host: host, previous: nil, capabilities: caps, includeAgents: { false },
                                                   skipLocalSubprocess: true, homeDirectoryOverride: home)
        #expect(off.mcpServers.isEmpty && off.agentSessions.isEmpty)
        #expect(off.capabilities?.agentHarnesses.isEmpty == true)

        // Switched off after the first check: nothing after that point is read.
        let calls = Counter()
        let flips = LocalMacMetricsCollector.collect(host: host, previous: nil, capabilities: caps,
                                                     includeAgents: { calls.next() == 1 },
                                                     skipLocalSubprocess: true, homeDirectoryOverride: home)
        #expect(flips.mcpServers.isEmpty && flips.agentSessions.isEmpty)
    }

    @Test("This Mac finds Claude Code sessions and MCP servers in a second profile folder")
    func thisMacClaudeProfiles() throws {
        let home = try tempDirectory("home")
        defer { try? FileManager.default.removeItem(at: home) }
        let fm = FileManager.default
        let project = home.appendingPathComponent(".claude.work/projects/-opt-apps-acme-api")
        try fm.createDirectory(at: project, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: project.appendingPathComponent("s1.jsonl"))
        // Two subagents of session s1: activity of s1, not sessions of their own.
        let subagents = project.appendingPathComponent("s1/subagents")
        try fm.createDirectory(at: subagents, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: subagents.appendingPathComponent("agent-a1.jsonl"))
        try Data("{}".utf8).write(to: subagents.appendingPathComponent("agent-a2.jsonl"))
        try Data(#"{"mcpServers":{"paper":{"type":"http","url":"http://127.0.0.1:29979/mcp"}}}"#.utf8)
            .write(to: home.appendingPathComponent(".claude.work/.claude.json"))
        try Data("{}".utf8).write(to: home.appendingPathComponent(".claude.json.backup")) // a file, not a profile

        #expect(LocalMacMetricsCollector.claudeConfigDirs(home: home.path) == [home.path + "/.claude", home.path + "/.claude.work"])
        let snap = LocalMacMetricsCollector.collect(host: .makeLocalhost(), previous: nil,
                                                    capabilities: HostCapabilities(agentHarnesses: [.claudeCode]),
                                                    includeAgents: { true }, skipLocalSubprocess: true,
                                                    homeDirectoryOverride: home)
        #expect(snap.agentSessions.map(\.harness) == [.claudeCode])
        #expect(snap.agentSessions.first?.state == .working)
        #expect(snap.agentSessions.first?.project == "acme/api")
        #expect(snap.agentSessions.first?.sessionLabel == "s1")
        #expect(snap.agentSessions.first?.detail == "~/.claude.work/projects")
        #expect(snap.mcpServers.map(\.name) == ["paper"])

        // The same server in ~/.claude.json and in the profile's file is one server, not two.
        try Data(#"{"mcpServers":{"paper":{"type":"http","url":"http://127.0.0.1:29979/mcp"},"notes":{"command":"notes-mcp"}}}"#.utf8)
            .write(to: home.appendingPathComponent(".claude.json"))
        let again = LocalMacMetricsCollector.collect(host: .makeLocalhost(), previous: nil,
                                                     capabilities: HostCapabilities(agentHarnesses: [.claudeCode]),
                                                     includeAgents: { true }, skipLocalSubprocess: true,
                                                     homeDirectoryOverride: home)
        #expect(again.mcpServers.map(\.name).sorted() == ["notes", "paper"])
        #expect(again.mcpServers.first { $0.name == "paper" }?.source == "Claude Code")
    }

    @Test("This Mac reads disk read/write counters and turns them into rates on the second poll")
    func thisMacDiskRates() throws {
        let counters = try #require(LocalMacMetricsCollector.readBlockDeviceCounters())
        #expect(counters.readSectors > 0)
        let host = HostConfig.makeLocalhost(collectAgents: false)
        let first = LocalMacMetricsCollector.collect(host: host, previous: nil, capabilities: HostCapabilities(),
                                                     includeAgents: { false }, skipLocalSubprocess: true)
        #expect(first.rawDiskCounters != nil && first.diskReadBytesPerSec == nil)
        Thread.sleep(forTimeInterval: 1.1)
        let second = LocalMacMetricsCollector.collect(host: host, previous: first, capabilities: HostCapabilities(),
                                                      includeAgents: { false }, skipLocalSubprocess: true)
        #expect((second.diskReadBytesPerSec ?? -1) >= 0 && (second.diskWriteBytesPerSec ?? -1) >= 0)
    }

    @Test("A server configured in several tools is counted once, with each tool named")
    func mcpServersCountedOnce() {
        let json = #"{"mcpServers":{"paper":{"url":"http://127.0.0.1:29979/mcp"},"notes":{"command":"notes-mcp"}}}"#
        let lines = ["MCPFILE:Claude Code", json, "--MCPFILE_END--", "MCPFILE:Pi", json, "--MCPFILE_END--",
                     "MCPFILE:Antigravity", #"{"mcpServers":{"paper":{"command":"paper-mcp"}}}"#, "--MCPFILE_END--"]
        let servers = EcosystemTelemetry.parseMCPs(lines, ports: [DevPortItem(port: 29979, process: "paper")], agentRawLines: [])
        #expect(servers.count == 2)
        let paper = servers.first { $0.name == "paper" }
        #expect(paper?.source == "Claude Code · Pi · Antigravity")
        #expect(paper?.transport == "http · stdio")
        #expect(paper?.isRunning == true)
    }

    final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var value = 0
        func next() -> Int { lock.withLock { value += 1; return value } }
    }

    @Test("A poll handed a stamp from before a change sends nothing")
    func oldStampSendsNothing() async throws {
        let dir = try tempDirectory("stamp")
        defer { try? FileManager.default.removeItem(at: dir) }
        let transport = RecordingTransport(), fences = ConnectionFences()
        let poller = NodePoller(transport: transport, historyStore: HistoryRingStore(baseDirectory: dir), fences: fences)
        let host = HostConfig(displayName: "web", hostname: "192.0.2.10", username: "ops", signIn: .clearViewKey)
        let stamp = fences.current(host.id) // the app copied the host here...
        fences.bump(host.id)                 // ...then the host was edited
        let results = await poller.pollAll(hosts: [host], stamps: [host.id: stamp], force: true)
        #expect(await transport.commands.isEmpty)
        #expect(results[host.id] == nil)
    }

    @Test("Hosts without a chosen sign-in stay idle and never connect")
    func idleWithoutSignIn() async throws {
        let dir = try tempDirectory("idle")
        defer { try? FileManager.default.removeItem(at: dir) }
        let transport = RecordingTransport()
        let poller = NodePoller(transport: transport, historyStore: HistoryRingStore(baseDirectory: dir))
        let host = HostConfig(displayName: "web", hostname: "192.0.2.10", username: "ops")
        let results = await poller.pollAll(hosts: [host], force: true)
        #expect(await transport.commands.isEmpty)
        #expect(results[host.id]?.status == .authError)
    }

    @Test("The widget snapshot holds only what the widget draws")
    func widgetSnapshotIsMinimal() throws {
        let host = HostConfig(displayName: "web", hostname: "secret-host.example.net", username: "secret-user",
                              signIn: .sshKeyFile(path: "/Users/example/.ssh/secret_key"),
                              hostKeyPin: HostKeyPin(endpoint: web, fingerprint: "SHA256:secretfp"))
        let snapshot = WidgetSnapshot(hosts: [host], snapshots: [:])
        let json = String(data: try JSONEncoder().encode(snapshot), encoding: .utf8)!
        #expect(json.contains("\"web\""))
        for secret in ["secret-host", "secret-user", "secret_key", "secretfp"] {
            #expect(!json.contains(secret))
        }
    }

    @Test("Local-network heads-up applies to private and .local addresses only")
    func localNetworkAddresses() {
        for local in ["192.168.1.20", "10.0.0.5", "172.20.1.1", "169.254.3.3", "nas.local"] {
            #expect(LocalNetwork.looksLocal(local), "\(local)")
        }
        for remote in ["192.0.2.10", "172.32.0.1", "100.64.1.2", "web-01.example.net", "10.0.0"] {
            #expect(!LocalNetwork.looksLocal(remote), "\(remote)")
        }
    }
}

// MARK: - Against a real SSH server, in process

/// Accepts one public key and records every user-auth request it sees.
final class RecordingAuth: NIOSSHServerUserAuthenticationDelegate, @unchecked Sendable {
    let allowed: NIOSSHPublicKey
    private let lock = NSLock()
    private var _requests = 0
    var requests: Int { lock.withLock { _requests } }

    /// How long to hold each answer, to leave time for a settings change mid-handshake.
    var delay: TimeAmount = .zero

    init(allowed: NIOSSHPublicKey) { self.allowed = allowed }

    var supportedAuthenticationMethods: NIOSSHAvailableUserAuthenticationMethods { .publicKey }

    func requestReceived(request: NIOSSHUserAuthenticationRequest, responsePromise: EventLoopPromise<NIOSSHUserAuthenticationOutcome>) {
        lock.withLock { _requests += 1 }
        let ok: Bool
        if case .publicKey(let offer) = request.request, offer.publicKey == allowed { ok = true } else { ok = false }
        responsePromise.futureResult.eventLoop.scheduleTask(in: delay) {
            responsePromise.succeed(ok ? .success : .failure)
        }
    }
}

final class RecordingExec: ExecDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var _commands: [String] = []
    var commands: [String] { lock.withLock { _commands } }

    struct Context: ExecCommandContext { func terminate() async throws {} }

    func start(command: String, outputHandler: ExecOutputHandler) async throws -> ExecCommandContext {
        lock.withLock { _commands.append(command) }
        try outputHandler.stdoutPipe.fileHandleForWriting.close()
        outputHandler.succeed(exitCode: 0)
        return Context()
    }

    func setEnvironmentValue(_ value: String, forKey key: String) async throws {}
}

@Suite("SSH handshake", .serialized)
struct HandshakeTests {
    @Test("Unknown host key: no sign-in attempt, no command. Confirmed key: connects. Different key: refused")
    func handshake() async throws {
        let dir = try tempDirectory("ssh")
        defer { try? FileManager.default.removeItem(at: dir) }

        let hostKey = makeHostKey()
        let userKey = SSHKeyGenerator.generateEd25519(comment: "t")
        let keyPath = dir.appendingPathComponent("id_ed25519").path
        try userKey.privateKeyPEM.write(toFile: keyPath, atomically: true, encoding: .utf8)
        let userPublic = try NIOSSHPublicKey(openSSHPublicKey: userKey.publicKeyOpenSSH)

        let auth = RecordingAuth(allowed: userPublic)
        let exec = RecordingExec()
        var server: SSHServer?
        var port = 0
        for _ in 0..<5 where server == nil {
            port = Int.random(in: 20_000...60_000)
            server = try? await SSHServer.host(host: "127.0.0.1", port: port, hostKeys: [hostKey.key], authenticationDelegate: auth)
        }
        guard let server else { Issue.record("could not start a local SSH server"); return }
        defer { Task { try? await server.close() } }
        server.enableExec(withDelegate: exec)

        let fences = ConnectionFences()
        let pool = CitadelSSHConnectionPool(
            passphrases: PassphraseCache(),
            clearViewKey: ClearViewKeyStore(baseDirectory: dir, useSecureEnclave: false),
            knownHostsURL: dir.appendingPathComponent("known_hosts"),
            fences: fences
        )
        var host = HostConfig(displayName: "local", hostname: "127.0.0.1", port: port, username: "ops", signIn: .sshKeyFile(path: keyPath))

        // 1. Unknown key: refused during key exchange.
        do {
            _ = try await pool.execute(command: "echo hi", on: host, timeout: 5)
            Issue.record("expected the unknown key to be refused")
        } catch SSHTransportError.hostKeyNotTrusted(let observation) {
            #expect(observation.fingerprint == hostKey.fingerprint)
            #expect(observation.endpoint == host.endpoint)
        }
        #expect(auth.requests == 0)
        #expect(exec.commands.isEmpty)

        // 2. Confirmed: connects and runs the command.
        host.hostKeyPin = HostKeyPin(endpoint: host.endpoint, fingerprint: hostKey.fingerprint)
        _ = try await pool.execute(command: "echo hi", on: host, timeout: 5)
        #expect(exec.commands == ["echo hi"])

        // 2b. A session that signed in before a change is not reused, even before its cleanup ran.
        let signIns = auth.requests
        fences.bump(host.id)
        _ = try await pool.execute(command: "echo hi", on: host, timeout: 5)
        #expect(auth.requests > signIns)
        #expect(exec.commands == ["echo hi", "echo hi"])

        // 2c. A @revoked line added to known_hosts while the session is open: the pooled session is not reused,
        //     and the key is refused before any command runs.
        let knownHosts = dir.appendingPathComponent("known_hosts")
        try "@revoked [127.0.0.1]:\(port) \(hostKey.line)\n".write(to: knownHosts, atomically: true, encoding: .utf8)
        do {
            _ = try await pool.execute(command: "echo revoked", on: host, timeout: 5)
            Issue.record("expected the revoked key to be refused on the open session")
        } catch SSHTransportError.hostKeyRefused {
        }
        #expect(exec.commands == ["echo hi", "echo hi"])
        try FileManager.default.removeItem(at: knownHosts)
        await pool.disconnectAll()

        // 3. A different confirmed key (the server's key "changed"): refused before sign-in.
        let requestsBefore = auth.requests
        host.hostKeyPin = HostKeyPin(endpoint: host.endpoint, fingerprint: makeHostKey().fingerprint)
        do {
            _ = try await pool.execute(command: "echo again", on: host, timeout: 5)
            Issue.record("expected the changed key to be refused")
        } catch SSHTransportError.hostKeyNotTrusted(let observation) {
            #expect(observation.replacing != nil)
        }
        #expect(auth.requests == requestsBefore)
        #expect(exec.commands == ["echo hi", "echo hi"])

        // 4. A global reset (new ClearView key, network change) while a host's very first sign-in is pending:
        //    that connection is never used and runs nothing.
        host.hostKeyPin = HostKeyPin(endpoint: host.endpoint, fingerprint: hostKey.fingerprint)
        let fresh = HostConfig(displayName: "fresh", hostname: "127.0.0.1", port: port, username: "ops",
                               signIn: .sshKeyFile(path: keyPath), hostKeyPin: host.hostKeyPin)
        auth.delay = .milliseconds(400)
        let pending = Task { [fresh] in try await pool.execute(command: "echo late", on: fresh, timeout: 5) }
        while auth.requests == requestsBefore { try await Task.sleep(for: .milliseconds(10)) } // sign-in has started
        fences.bumpAll()
        await pool.disconnectAll()
        do {
            _ = try await pending.value
            Issue.record("expected the connection to be superseded")
        } catch SSHTransportError.superseded {
        }
        #expect(exec.commands == ["echo hi", "echo hi"])
        auth.delay = .zero

        // 5. A command stamped before a change (built by a poll, then the host changed) is refused at dispatch.
        let stamp = fences.current(host.id)
        fences.bump(host.id)
        do {
            _ = try await pool.execute(command: "echo stale", on: host, timeout: 5, fence: stamp)
            Issue.record("expected the stale command to be refused")
        } catch SSHTransportError.superseded {
        }
        #expect(exec.commands == ["echo hi", "echo hi"])

        // 6. The server's key is swapped while ClearView still holds the original pin: refused before sign-in.
        try await server.close()
        let impostorKey = makeHostKey()
        let impostorAuth = RecordingAuth(allowed: userPublic)
        let impostor = try await SSHServer.host(host: "127.0.0.1", port: port, hostKeys: [impostorKey.key], authenticationDelegate: impostorAuth)
        defer { Task { try? await impostor.close() } }
        let impostorExec = RecordingExec()
        impostor.enableExec(withDelegate: impostorExec)
        await pool.disconnectAll()
        do {
            _ = try await pool.execute(command: "echo swapped", on: host, timeout: 5)
            Issue.record("expected the swapped key to be refused")
        } catch SSHTransportError.hostKeyNotTrusted(let observation) {
            #expect(observation.fingerprint == impostorKey.fingerprint)
            #expect(observation.replacing == hostKey.fingerprint)
        }
        #expect(impostorAuth.requests == 0)
        #expect(impostorExec.commands.isEmpty)
    }
}

@Suite("One running copy")
struct SingleInstanceLockTests {
    @Test("A second copy cannot take the lock until the first lets it go")
    func secondCopyRefused() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cv-lock-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        var first: SingleInstanceLock? = Self.lock(SingleInstanceLock.acquire(in: dir))
        #expect(first != nil)
        guard case .heldByAnotherCopy = SingleInstanceLock.acquire(in: dir) else {
            Issue.record("a second copy took the lock")
            return
        }
        first = nil
        #expect(Self.lock(SingleInstanceLock.acquire(in: dir)) != nil)
    }

    @Test("A folder the lock cannot be made in is reported as unavailable, not as another copy")
    func unwritableFolder() {
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent("cv-none-\(UUID().uuidString)/deeper")
        guard case .unavailable = SingleInstanceLock.acquire(in: missing) else {
            Issue.record("expected unavailable")
            return
        }
    }

    private static func lock(_ outcome: SingleInstanceLock.Outcome) -> SingleInstanceLock? {
        if case .acquired(let lock) = outcome { return lock }
        return nil
    }
}
