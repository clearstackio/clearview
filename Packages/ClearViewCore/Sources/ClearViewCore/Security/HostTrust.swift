import CryptoKit
import Foundation

// MARK: - Endpoints and fingerprints

/// A server address as trust sees it: lowercased host, trimmed, plus port.
public struct HostEndpoint: Hashable, Sendable, Codable, CustomStringConvertible {
    public let host: String
    public let port: Int

    public init(host: String, port: Int) {
        self.host = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        self.port = port
    }

    public var description: String { "\(host):\(port)" }

    /// The port typed in a form: a whole number from 1 to 65535, or nil. Never a silent default.
    public static func port(from text: String) -> Int? {
        Int(text.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { (1...65_535).contains($0) ? $0 : nil }
    }

    /// How OpenSSH writes this endpoint in known_hosts.
    var knownHostsName: String { port == 22 ? host : "[\(host)]:\(port)" }
}

public enum HostKeyFingerprint {
    /// `SHA256:…` exactly as `ssh-keygen -lf` prints it.
    public static func sha256(ofKeyBlob blob: Data) -> String {
        let digest = Data(SHA256.hash(data: blob)).base64EncodedString()
        return "SHA256:" + digest.trimmingCharacters(in: CharacterSet(charactersIn: "="))
    }
}

/// A confirmed host key, bound to the endpoint it was confirmed for.
public struct HostKeyPin: Codable, Hashable, Sendable {
    public let endpoint: HostEndpoint
    public let fingerprint: String

    public init(endpoint: HostEndpoint, fingerprint: String) {
        self.endpoint = endpoint
        self.fingerprint = fingerprint
    }
}

/// The host key a server showed while it was not yet trusted. Only the person's "Trust and add" turns it into a pin,
/// and only for the same endpoint.
/// Which hop a host key belongs to: the server itself, or the jump host ClearView reaches it through.
public enum HostKeyRole: String, Hashable, Sendable, Codable {
    case server, jump
}

public struct HostKeyObservation: Hashable, Sendable {
    public let endpoint: HostEndpoint
    public let fingerprint: String
    /// The fingerprint the person confirmed before, when the server's key changed. Commit is compare-and-set on it.
    public let replacing: String?
    public let role: HostKeyRole

    public init(endpoint: HostEndpoint, fingerprint: String, replacing: String? = nil, role: HostKeyRole = .server) {
        self.endpoint = endpoint
        self.fingerprint = fingerprint
        self.replacing = replacing
        self.role = role
    }

    /// True when this key was seen at the hop `host` has for this role, at its current address and port.
    public func matches(_ host: HostConfig) -> Bool {
        switch role {
        case .server: return endpoint == host.endpoint
        case .jump: return host.jump.map { $0.endpoint == endpoint } ?? false
        }
    }

    /// The same observation for another hop (the host-key check does not know which hop it is checking).
    func `for`(_ role: HostKeyRole) -> HostKeyObservation {
        HostKeyObservation(endpoint: endpoint, fingerprint: fingerprint, replacing: replacing, role: role)
    }
}

// MARK: - ~/.ssh/known_hosts (read only)

public struct KnownHostsFile: Sendable {
    public enum Answer: Equatable, Sendable {
        case trusted
        case differentKey
        case revoked
        /// A matching `@cert-authority` line: certificates are not supported, so this is not first contact either.
        case certificateAuthority
        case unknown
    }

    enum Marker: Sendable { case none, revoked, certAuthority }

    struct Entry: Sendable {
        let patterns: [String]
        let fingerprint: String
        let marker: Marker

        /// OpenSSH rule: some pattern matches and no negated (`!`) pattern does.
        func matches(_ endpoint: HostEndpoint) -> Bool {
            var matched = false
            for pattern in patterns {
                if pattern.hasPrefix("!") {
                    if KnownHostsFile.pattern(String(pattern.dropFirst()), matches: endpoint) { return false }
                } else if KnownHostsFile.pattern(pattern, matches: endpoint) {
                    matched = true
                }
            }
            return matched
        }
    }

    let entries: [Entry]
    /// Set when the file exists but could not be read. Trust then refuses rather than guessing.
    public let readError: String?

    public init(contents: String, readError: String? = nil) {
        self.readError = readError
        var parsed: [Entry] = []
        for raw in contents.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("#") else { continue }
            var fields = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            var marker = Marker.none
            if let first = fields.first, first.hasPrefix("@") {
                switch first {
                case "@revoked": marker = .revoked
                case "@cert-authority": marker = .certAuthority
                default: continue
                }
                fields.removeFirst()
            }
            guard fields.count >= 3, let blob = Data(base64Encoded: fields[2]) else { continue }
            parsed.append(Entry(
                patterns: fields[0].split(separator: ",").map(String.init),
                fingerprint: HostKeyFingerprint.sha256(ofKeyBlob: blob),
                marker: marker
            ))
        }
        entries = parsed
    }

    /// Reads the file directly: "no such file" is an empty file; any other failure is kept as `readError`.
    public static func load(from url: URL = SSHPaths.sshDirectory.appendingPathComponent("known_hosts")) -> KnownHostsFile {
        do {
            return KnownHostsFile(contents: try String(contentsOf: url, encoding: .utf8))
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return KnownHostsFile(contents: "")
        } catch {
            return KnownHostsFile(contents: "", readError: error.localizedDescription)
        }
    }

    public func answer(for endpoint: HostEndpoint, fingerprint: String) -> Answer {
        let matching = entries.filter { $0.matches(endpoint) }
        if matching.contains(where: { $0.marker == .revoked && $0.fingerprint == fingerprint }) { return .revoked }
        if matching.contains(where: { $0.marker == .certAuthority }) { return .certificateAuthority }
        let keys = matching.filter { $0.marker == .none }
        if keys.contains(where: { $0.fingerprint == fingerprint }) { return .trusted }
        return keys.isEmpty ? .unknown : .differentKey
    }

    /// One host pattern: hashed (`|1|salt|hash`) or a name with `*` and `?` wildcards, case-insensitive.
    static func pattern(_ pattern: String, matches endpoint: HostEndpoint) -> Bool {
        let name = endpoint.knownHostsName
        if pattern.hasPrefix("|1|") {
            let parts = pattern.split(separator: "|", omittingEmptySubsequences: true)
            guard parts.count == 3,
                  let salt = Data(base64Encoded: String(parts[1])),
                  let hash = Data(base64Encoded: String(parts[2]))
            else { return false }
            let mac = HMAC<Insecure.SHA1>.authenticationCode(for: Data(name.utf8), using: SymmetricKey(data: salt))
            return Data(mac) == hash
        }
        return glob(Array(pattern.lowercased()), Array(name))
    }

    private static func glob(_ p: [Character], _ s: [Character]) -> Bool {
        var pi = 0, si = 0, star = -1, mark = 0
        while si < s.count {
            if pi < p.count, p[pi] == "?" || p[pi] == s[si] {
                pi += 1; si += 1
            } else if pi < p.count, p[pi] == "*" {
                star = pi; mark = si; pi += 1
            } else if star >= 0 {
                pi = star + 1; mark += 1; si = mark
            } else {
                return false
            }
        }
        while pi < p.count, p[pi] == "*" { pi += 1 }
        return pi == p.count
    }
}

// MARK: - The trust decision

public enum HostTrustDecision: Equatable, Sendable {
    case trusted
    /// Not trusted yet: the person must confirm this observation.
    case needsConfirmation(HostKeyObservation)
    /// Refused: the key differs from what ClearView or known_hosts expects, or it is revoked.
    case refused(String)
}

public enum HostTrust {
    /// See docs/signin-privacy.md, "Trust". Revocation first; then the host's confirmed fingerprint;
    /// then `~/.ssh/known_hosts`; otherwise the person must confirm.
    public static func decide(
        endpoint: HostEndpoint,
        fingerprint: String,
        confirmed: String?,
        knownHosts: KnownHostsFile
    ) -> HostTrustDecision {
        if let readError = knownHosts.readError {
            return .refused("Could not read ~/.ssh/known_hosts: \(readError)")
        }
        let fromKnownHosts = knownHosts.answer(for: endpoint, fingerprint: fingerprint)
        if fromKnownHosts == .revoked {
            return .refused("\(endpoint) offered a host key that ~/.ssh/known_hosts marks as revoked.")
        }
        if fromKnownHosts == .certificateAuthority {
            return .refused("~/.ssh/known_hosts trusts \(endpoint) through a certificate authority, which ClearView does not support.")
        }
        if let confirmed {
            if confirmed == fingerprint { return .trusted }
            return .needsConfirmation(HostKeyObservation(endpoint: endpoint, fingerprint: fingerprint, replacing: confirmed))
        }
        switch fromKnownHosts {
        case .trusted:
            return .trusted
        case .differentKey:
            return .refused("\(endpoint) offered a host key that differs from the one in ~/.ssh/known_hosts.")
        case .unknown, .revoked, .certificateAuthority:
            return .needsConfirmation(HostKeyObservation(endpoint: endpoint, fingerprint: fingerprint))
        }
    }
}
