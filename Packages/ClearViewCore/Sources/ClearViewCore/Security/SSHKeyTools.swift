@preconcurrency import Citadel
import CryptoKit
import Foundation

// MARK: - Native Ed25519 Key Generator (OpenSSH Format)

public enum SSHKeyGenerator {
    public struct GeneratedKeyPair: Sendable {
        public let privateKeyPEM: String
        public let publicKeyOpenSSH: String
    }

    /// Generates an Ed25519 keypair in standard OpenSSH private & public key formats using Apple CryptoKit.
    public static func generateEd25519(comment: String = "clearview") -> GeneratedKeyPair {
        let privateKey = Curve25519.Signing.PrivateKey()
        let seed = privateKey.rawRepresentation // 32 bytes
        let pub = privateKey.publicKey.rawRepresentation // 32 bytes

        let keyType = Data("ssh-ed25519".utf8)
        var pubBlob = Data()
        appendSSHString(keyType, to: &pubBlob)
        appendSSHString(pub, to: &pubBlob)

        let publicKeyOpenSSH = "ssh-ed25519 \(pubBlob.base64EncodedString()) \(comment)"

        // Build OpenSSH private key binary format (openssh-key-v1)
        let checkInt = UInt32.random(in: UInt32.min...UInt32.max)
        var privSection = Data()
        appendUInt32(checkInt, to: &privSection)
        appendUInt32(checkInt, to: &privSection)
        appendSSHString(keyType, to: &privSection)
        appendSSHString(pub, to: &privSection)
        var combinedPriv = Data()
        combinedPriv.append(seed)
        combinedPriv.append(pub)
        appendSSHString(combinedPriv, to: &privSection)
        appendSSHString(Data(comment.utf8), to: &privSection)

        // Pad to 8-byte boundary with 1, 2, 3, ...
        let blockSize = 8
        let remainder = privSection.count % blockSize
        if remainder != 0 {
            let padLen = blockSize - remainder
            for i in 1...padLen {
                privSection.append(UInt8(i))
            }
        }

        var full = Data("openssh-key-v1\0".utf8)
        appendSSHString(Data("none".utf8), to: &full) // ciphername
        appendSSHString(Data("none".utf8), to: &full) // kdfname
        appendSSHString(Data(), to: &full)             // kdfoptions
        appendUInt32(1, to: &full)                     // number of keys
        appendSSHString(pubBlob, to: &full)            // public key
        appendSSHString(privSection, to: &full)        // private key section

        let b64 = full.base64EncodedString()
        var wrappedLines: [String] = ["-----BEGIN OPENSSH PRIVATE KEY-----"]
        var idx = b64.startIndex
        while idx < b64.endIndex {
            let next = b64.index(idx, offsetBy: 70, limitedBy: b64.endIndex) ?? b64.endIndex
            wrappedLines.append(String(b64[idx..<next]))
            idx = next
        }
        wrappedLines.append("-----END OPENSSH PRIVATE KEY-----")

        return GeneratedKeyPair(
            privateKeyPEM: wrappedLines.joined(separator: "\n") + "\n",
            publicKeyOpenSSH: publicKeyOpenSSH
        )
    }

    private static func appendUInt32(_ value: UInt32, to data: inout Data) {
        var big = value.bigEndian
        withUnsafeBytes(of: &big) { data.append(contentsOf: $0) }
    }

    private static func appendSSHString(_ bytes: Data, to data: inout Data) {
        appendUInt32(UInt32(bytes.count), to: &data)
        data.append(bytes)
    }
}

// MARK: - ~/.ssh/config, as ssh itself resolves it

/// A jump host as `ssh -G` resolved it.
public struct ImportedJump: Equatable, Sendable {
    public let hostname: String
    public let port: Int
    public let username: String
    /// Expanded path of the key ssh would use for it, if one exists on disk.
    public let identityFile: String?
}

/// A `Host` alias with the settings OpenSSH applies to it (`Host *`, `Include`, `Match`, first value wins).
public struct ImportedSSHHost: Identifiable, Equatable, Sendable {
    public var id: String { alias }
    public let alias: String
    public let hostname: String
    public let username: String
    public let port: Int
    /// Expanded path of the key ssh would use, if one exists on disk.
    public let identityFile: String?
    public let jump: ImportedJump?
}

/// Reads `~/.ssh/config` the way OpenSSH does, by asking OpenSSH: `ssh -G <alias>` prints the final settings for
/// a host without connecting. Only hosts ClearView can connect to come back (at most one jump host, no
/// ProxyCommand). See docs/signin-privacy.md, "Jump host".
public enum SSHConfigImporter {
    static let sshPath = "/usr/bin/ssh"

    /// Every concrete alias in the config and the files it includes (no wildcards or negations), in order.
    public static func aliases(configURL: URL = SSHPaths.sshDirectory.appendingPathComponent("config"),
                               home: URL = SSHPaths.home) -> [String] {
        var seen: [String] = []
        func read(_ url: URL, depth: Int) {
            guard depth < 8, let text = try? String(contentsOf: url, encoding: .utf8) else { return }
            for rawLine in text.split(whereSeparator: \.isNewline) {
                let line = (rawLine.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? "")
                    .trimmingCharacters(in: .whitespaces)
                let parts = line.split(maxSplits: 1, whereSeparator: { $0.isWhitespace || $0 == "=" })
                guard parts.count == 2 else { continue }
                let values = parts[1].split(whereSeparator: \.isWhitespace).map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "\"")) }
                switch parts[0].lowercased() {
                case "host":
                    for alias in values where usableAlias(alias) && !seen.contains(alias) { seen.append(alias) }
                case "include":
                    for pattern in values { for file in includedFiles(pattern, home: home) { read(file, depth: depth + 1) } }
                default:
                    break
                }
            }
        }
        read(configURL, depth: 0)
        return seen
    }

    /// Every alias ClearView can connect to, resolved by ssh. Empty when ssh is not available.
    public static func importHosts(configURL: URL? = nil, home: URL = SSHPaths.home) -> [ImportedSSHHost] {
        let config = configURL ?? SSHPaths.sshDirectory.appendingPathComponent("config")
        // Resolved in parallel: each ssh -G may take a moment (Match exec, canonicalization).
        let names = aliases(configURL: config, home: home)
        let results = ResolvedList(count: names.count)
        DispatchQueue.concurrentPerform(iterations: names.count) { index in
            results.set(index, resolve(names[index], configURL: configURL, home: home))
        }
        return results.values
    }

    /// One alias as ssh resolves it, with its jump host. nil if ClearView cannot connect that way.
    public static func resolve(_ alias: String, configURL: URL? = nil, home: URL = SSHPaths.home) -> ImportedSSHHost? {
        guard let settings = sshG(alias, configURL: configURL).map(parseResolved) else { return nil }
        guard settings.proxyCommand == nil else { return nil }
        var jump: ImportedJump?
        if let spec = settings.proxyJump {
            guard let target = parseJumpSpec(spec),
                  let resolved = sshG(target.host, configURL: configURL).map(parseResolved),
                  resolved.proxyJump == nil, resolved.proxyCommand == nil // one hop only
            else { return nil }
            jump = ImportedJump(hostname: resolved.hostname ?? target.host, port: target.port ?? resolved.port,
                                username: target.user ?? resolved.user ?? NSUserName(),
                                identityFile: pickIdentity(resolved.identityFiles, home: home))
        }
        return ImportedSSHHost(alias: alias, hostname: settings.hostname ?? alias, username: settings.user ?? NSUserName(),
                               port: settings.port, identityFile: pickIdentity(settings.identityFiles, home: home), jump: jump)
    }

    // MARK: Pieces (internal for tests)

    struct Resolved: Equatable {
        var hostname: String?
        var user: String?
        var port = 22
        var identityFiles: [String] = []
        var proxyJump: String?
        var proxyCommand: String?
    }

    /// The lines of `ssh -G` output ClearView uses.
    static func parseResolved(_ text: String) -> Resolved {
        var r = Resolved()
        for line in text.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: " ", maxSplits: 1)
            guard parts.count == 2 else { continue }
            let value = String(parts[1])
            switch parts[0] {
            case "hostname": r.hostname = value
            case "user": r.user = value
            case "port": r.port = Int(value).flatMap { (1...65_535).contains($0) ? $0 : nil } ?? 22
            case "identityfile": r.identityFiles.append(value)
            case "proxyjump": r.proxyJump = value.lowercased() == "none" ? nil : value
            case "proxycommand": r.proxyCommand = value.lowercased() == "none" ? nil : value
            default: break
            }
        }
        return r
    }

    /// `[user@]host[:port]` or `ssh://[user@]host[:port]`, one hop only (no commas).
    static func parseJumpSpec(_ spec: String) -> (user: String?, host: String, port: Int?)? {
        var rest = spec.trimmingCharacters(in: .whitespaces)
        guard !rest.isEmpty, !rest.contains(",") else { return nil }
        if rest.hasPrefix("ssh://") { rest.removeFirst(6) }
        var user: String?
        if let at = rest.lastIndex(of: "@") {
            user = String(rest[..<at])
            rest = String(rest[rest.index(after: at)...])
        }
        var port: Int?
        if rest.hasPrefix("["), let close = rest.firstIndex(of: "]") { // [IPv6]:port
            let host = String(rest[rest.index(after: rest.startIndex)..<close])
            let after = rest[rest.index(after: close)...]
            if after.hasPrefix(":") { port = Int(after.dropFirst()) }
            rest = host
        } else if let colon = rest.lastIndex(of: ":"), rest.firstIndex(of: ":") == colon {
            port = Int(rest[rest.index(after: colon)...])
            rest = String(rest[..<colon])
        }
        guard usableAlias(rest), user.map({ !$0.isEmpty }) ?? true, port.map({ (1...65_535).contains($0) }) ?? true else { return nil }
        return (user, rest, port)
    }

    /// The first Ed25519 key ssh would offer that exists (the only kind ClearView signs with), judged by its
    /// `.pub` file. nil when there is none: the person picks a key in the form.
    static func pickIdentity(_ files: [String], home: URL) -> String? {
        files.map { SSHPaths.expand($0, home: home) }.first { path in
            FileManager.default.fileExists(atPath: path)
                && (try? String(contentsOfFile: path + ".pub", encoding: .utf8))?.hasPrefix("ssh-ed25519") == true
        }
    }

    /// A name ssh can be asked about: no wildcard, negation, option-like dash or whitespace.
    static func usableAlias(_ name: String) -> Bool {
        !name.isEmpty && !name.hasPrefix("-") && !name.contains(where: { "*?!".contains($0) || $0.isWhitespace || $0.isNewline })
    }

    private static func includedFiles(_ pattern: String, home: URL) -> [URL] {
        var path = SSHPaths.expand(pattern, home: home)
        if !path.hasPrefix("/") { path = home.appendingPathComponent(".ssh").appendingPathComponent(path).path }
        var results = glob_t()
        defer { globfree(&results) }
        guard glob(path, 0, nil, &results) == 0 else { return [] }
        return (0..<Int(results.gl_pathc)).compactMap { results.gl_pathv[$0].map { URL(fileURLWithPath: String(cString: $0)) } }
    }

    /// Runs `ssh -G -- <name>` (no shell; the name is one argument after `--`). `configURL` (tests) is passed as
    /// `-F`. nil if ssh is missing, fails or takes more than 3 s.
    static func sshG(_ name: String, configURL: URL?) -> String? {
        guard usableAlias(name), FileManager.default.isExecutableFile(atPath: sshPath) else { return nil }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: sshPath)
        proc.arguments = (configURL.map { ["-F", $0.path] } ?? []) + ["-G", "--", name]
        let out = Pipe()
        proc.standardOutput = out
        proc.standardError = FileHandle.nullDevice
        proc.standardInput = FileHandle.nullDevice
        do { try proc.run() } catch { return nil }
        let done = DispatchSemaphore(value: 0)
        let data = OutputCollector()
        DispatchQueue.global().async(flags: .inheritQoS) {
            data.set(out.fileHandleForReading.readDataToEndOfFile().prefix(64 * 1024))
            done.signal()
        }
        if done.wait(timeout: .now() + 3) == .timedOut {
            proc.terminate()
            return nil
        }
        proc.waitUntilExit()
        guard proc.terminationStatus == 0 else { return nil }
        return String(data: data.get(), encoding: .utf8)
    }

    private final class ResolvedList: @unchecked Sendable {
        private let lock = NSLock()
        private var items: [ImportedSSHHost?]
        init(count: Int) { items = Array(repeating: nil, count: count) }
        func set(_ index: Int, _ value: ImportedSSHHost?) { lock.withLock { items[index] = value } }
        var values: [ImportedSSHHost] { lock.withLock { items.compactMap { $0 } } }
    }

    private final class OutputCollector: @unchecked Sendable {
        private let lock = NSLock()
        private var data = Data()
        func set(_ value: Data) { lock.withLock { data = value } }
        func get() -> Data { lock.withLock { data } }
    }
}
