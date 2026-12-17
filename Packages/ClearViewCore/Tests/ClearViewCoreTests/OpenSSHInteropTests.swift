#if os(macOS)
@preconcurrency import Citadel
import Foundation
@preconcurrency import NIOSSH
import Testing
@testable import ClearViewCore

@Suite("OpenSSH interoperability")
struct OpenSSHInteropTests {
    @Test("AES-GCM with disjoint MAC lists works directly and on either hop")
    func hardenedServer() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("clearview-openssh-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: directory) }

        let key = SSHKeyGenerator.generateEd25519(comment: "integration")
        let keyFile = directory.appendingPathComponent("user")
        let authorizedKeys = directory.appendingPathComponent("authorized_keys")
        try key.privateKeyPEM.write(to: keyFile, atomically: true, encoding: .utf8)
        try (key.publicKeyOpenSSH + "\n").write(to: authorizedKeys, atomically: true, encoding: .utf8)

        let username = NSUserName()
        let plain = try await OpenSSHServer.start(in: directory, named: "default", authorizedKeys: authorizedKeys)
        defer { plain.stop() }
        let pool = CitadelSSHConnectionPool(
            passphrases: PassphraseCache(),
            clearViewKey: ClearViewKeyStore(baseDirectory: directory, useSecureEnclave: false),
            knownHostsURL: directory.appendingPathComponent("known_hosts")
        )
        let userKey = try SSHKeyFile.parseEd25519(key.privateKeyPEM, path: keyFile.path, passphrase: nil)

        for (cipher, mac) in [
            ("aes256-gcm@openssh.com", "hmac-sha2-512-etm@openssh.com"),
            ("aes128-gcm@openssh.com", "hmac-sha2-256-etm@openssh.com"),
        ] {
            let hardened = try await OpenSSHServer.start(in: directory, named: cipher, authorizedKeys: authorizedKeys,
                                                        cipher: cipher, mac: mac)
            defer { hardened.stop() }
            let unpatched = SSHClientSettings(
                host: hardened.endpoint.host, port: hardened.endpoint.port,
                authenticationMethod: { .ed25519(username: username, privateKey: userKey) },
                hostKeyValidator: .trustedKeys([hardened.publicKey])
            )
            do {
                let client = try await SSHClient.connect(to: unpatched)
                try await client.close()
                Issue.record("Expected the dependency's default client to reject the disjoint MACs for \(cipher)")
            } catch let error as NIOSSHError {
                #expect(error.type == .keyExchangeNegotiationFailure)
            }

            let routes: [(OpenSSHServer, OpenSSHServer?)] = [(hardened, nil), (hardened, plain), (plain, hardened)]
            for (server, jump) in routes {
                var host = HostConfig(displayName: "OpenSSH", hostname: server.endpoint.host, port: server.endpoint.port,
                                      username: username, signIn: .sshKeyFile(path: keyFile.path))
                if let jump {
                    host.jump = JumpHost(hostname: jump.endpoint.host, port: jump.endpoint.port, username: username)
                    do {
                        _ = try await pool.execute(command: "printf 'connected'", on: host, timeout: 5)
                        Issue.record("Expected an unknown jump host key to be refused")
                    } catch SSHTransportError.hostKeyNotTrusted(let observation) {
                        #expect(observation.role == .jump)
                        #expect(observation.fingerprint == jump.pin.fingerprint)
                    }
                    host.jump?.hostKeyPin = jump.pin
                }
                do {
                    _ = try await pool.execute(command: "printf 'connected'", on: host, timeout: 5)
                    Issue.record("Expected an unknown server key to be refused")
                } catch SSHTransportError.hostKeyNotTrusted(let observation) {
                    #expect(observation.role == .server)
                    #expect(observation.fingerprint == server.pin.fingerprint)
                }
                host.hostKeyPin = server.pin
                let result = try await pool.execute(command: "printf 'connected'", on: host, timeout: 5)
                #expect(result.output == "connected")
                await pool.disconnectAll()
            }
        }
    }
}

private struct OpenSSHServer {
    let process: Process
    let pin: HostKeyPin
    let publicKey: NIOSSHPublicKey

    var endpoint: HostEndpoint { pin.endpoint }

    func stop() {
        if process.isRunning { process.terminate() }
        process.waitUntilExit()
    }

    static func start(in directory: URL, named name: String, authorizedKeys: URL,
                      cipher: String? = nil, mac: String? = nil) async throws -> OpenSSHServer {
        let key = SSHKeyGenerator.generateEd25519(comment: "host")
        let hostKey = directory.appendingPathComponent(name + ".key")
        let log = directory.appendingPathComponent(name + ".log")
        try key.privateKeyPEM.write(to: hostKey, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: hostKey.path)
        let publicKey = try NIOSSHPublicKey(openSSHPublicKey: key.publicKeyOpenSSH)
        let keyBlob = try #require(key.publicKeyOpenSSH.split(separator: " ").dropFirst().first.flatMap {
            Data(base64Encoded: String($0))
        })

        for _ in 0..<5 {
            try Data().write(to: log)
            let output = try FileHandle(forWritingTo: log)
            defer { try? output.close() }
            let port = Int.random(in: 20_000...60_000)
            let endpoint = HostEndpoint(host: "127.0.0.1", port: port)
            let server = OpenSSHServer(process: Process(),
                                       pin: HostKeyPin(endpoint: endpoint, fingerprint: HostKeyFingerprint.sha256(ofKeyBlob: keyBlob)),
                                       publicKey: publicKey)
            server.process.executableURL = URL(fileURLWithPath: "/usr/sbin/sshd")
            var arguments = [
                "-D", "-e", "-f", "/dev/null", "-p", String(port),
                "-o", "ListenAddress=127.0.0.1", "-o", "HostKey=\(hostKey.path)",
                "-o", "AuthorizedKeysFile=\(authorizedKeys.path)", "-o", "PidFile=none",
                "-o", "StrictModes=no", "-o", "UsePAM=no", "-o", "PasswordAuthentication=no",
                "-o", "KbdInteractiveAuthentication=no", "-o", "PermitUserRC=no", "-o", "AllowTcpForwarding=yes",
            ]
            if let cipher { arguments += ["-o", "Ciphers=\(cipher)"] }
            if let mac { arguments += ["-o", "MACs=\(mac)"] }
            server.process.arguments = arguments
            server.process.standardError = output
            try server.process.run()
            var ready = false
            defer { if !ready { server.stop() } }
            for _ in 0..<100 where server.process.isRunning {
                if (try String(contentsOf: log, encoding: .utf8)).contains("Server listening") {
                    ready = true
                    return server
                }
                try await Task.sleep(for: .milliseconds(20))
            }
        }
        throw SSHTransportError.connectionFailed(try String(contentsOf: log, encoding: .utf8))
    }
}
#endif
