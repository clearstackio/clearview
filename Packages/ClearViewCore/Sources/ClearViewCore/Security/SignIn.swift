import CCitadelBcrypt
@preconcurrency import Citadel
import CommonCrypto
import CryptoKit
import Foundation
@preconcurrency import NIOSSH

// MARK: - How a server is signed in to

/// The two ways ClearView signs in. See docs/signin-privacy.md.
public enum SignInMethod: Codable, Sendable, Hashable {
    /// An Ed25519 key the person already has, read in place. Only the path is stored.
    case sshKeyFile(path: String)
    /// ClearView's own key: Secure Enclave, or a key file in ClearView's private folder on Macs without one.
    case clearViewKey

    /// A draft before the person picked a key.
    public static let notChosen = SignInMethod.sshKeyFile(path: "")

    public var isChosen: Bool { self != .notChosen }

    public var label: String {
        switch self {
        case .sshKeyFile(let path): return path.isEmpty ? "Not chosen" : SSHPaths.abbreviate(path)
        case .clearViewKey: return "ClearView key"
        }
    }
}

public enum SignInError: Error, LocalizedError, Sendable, Equatable {
    case notChosen
    case keyFileMissing(String)
    case passphraseNeeded(path: String)
    case wrongPassphrase(path: String)
    case unsupportedKey(String)

    public var errorDescription: String? {
        switch self {
        case .notChosen:
            return "Choose how to sign in to this server."
        case .keyFileMissing(let path):
            return "Key file not found: \(SSHPaths.abbreviate(path))"
        case .passphraseNeeded(let path):
            return "\(SSHPaths.abbreviate(path)) is locked. Enter its passphrase."
        case .wrongPassphrase(let path):
            return "That passphrase does not unlock \(SSHPaths.abbreviate(path))."
        case .unsupportedKey(let detail):
            return detail
        }
    }
}

// MARK: - Paths

public enum SSHPaths {
    public static var home: URL { FileManager.default.homeDirectoryForCurrentUser }
    public static var sshDirectory: URL { home.appendingPathComponent(".ssh", isDirectory: true) }

    public static func expand(_ path: String, home: URL = SSHPaths.home) -> String {
        if path == "~" { return home.path }
        if path.hasPrefix("~/") { return home.appendingPathComponent(String(path.dropFirst(2))).path }
        return path
    }

    public static func abbreviate(_ path: String, home: URL = SSHPaths.home) -> String {
        let h = home.path
        return path.hasPrefix(h + "/") ? "~" + path.dropFirst(h.count) : path
    }

    /// Private key files in `~/.ssh` that have a matching `.pub` next to them.
    public static func keyFiles(in directory: URL = SSHPaths.sshDirectory) -> [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        let set = Set(names)
        return names
            .filter { !$0.hasSuffix(".pub") && set.contains($0 + ".pub") }
            .sorted()
            .map { directory.appendingPathComponent($0).path }
    }
}

// MARK: - OpenSSH Ed25519 key files

public enum SSHKeyFile {
    /// Loads an Ed25519 private key from an OpenSSH key file.
    /// Throws `.passphraseNeeded` for a locked file when no passphrase is given.
    public static func loadEd25519(path: String, passphrase: String? = nil) throws -> Curve25519.Signing.PrivateKey {
        let expanded = SSHPaths.expand(path)
        guard !expanded.isEmpty else { throw SignInError.notChosen }
        guard let text = readKeyText(expanded) else {
            throw SignInError.keyFileMissing(expanded)
        }
        return try parseEd25519(text, path: expanded, passphrase: passphrase)
    }

    /// A key file's text, only if it is a regular file of at most 64 KiB (an Ed25519 key is under 1 KiB). A path
    /// that names a FIFO or a device would otherwise block the read forever.
    static func readKeyText(_ path: String) -> String? {
        // Follow a symlink (a key kept in a dotfiles repository) and check the file it points to.
        let target = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: target),
              attributes[.type] as? FileAttributeType == .typeRegular,
              let size = attributes[.size] as? NSNumber, size.intValue <= 65_536
        else { return nil }
        return try? String(contentsOfFile: target, encoding: .utf8)
    }

    /// True when the file is a passphrase-protected OpenSSH key. Reads only the unencrypted header.
    public static func isLocked(path: String) -> Bool {
        guard let text = readKeyText(SSHPaths.expand(path)) else { return false }
        return OpenSSHKeyHeader(text)?.isEncrypted == true
    }

    /// Reads an `openssh-key-v1` Ed25519 file, plain or locked with `aes256-ctr` / `aes128-ctr` + `bcrypt` (any
    /// number of rounds). ClearView parses the file itself: it is short, and it avoids the SSH library's limits.
    public static func parseEd25519(_ text: String, path: String, passphrase: String?) throws -> Curve25519.Signing.PrivateKey {
        let name = SSHPaths.abbreviate(path)
        guard let header = OpenSSHKeyHeader(text), let file = OpenSSHKeyFile(text) else {
            throw SignInError.unsupportedKey("\(name) is not an OpenSSH private key. ClearView uses Ed25519 keys (ssh-keygen -t ed25519).")
        }
        guard header.keyType == "ssh-ed25519" else {
            throw SignInError.unsupportedKey("\(name) is a \(header.keyType) key. ClearView uses Ed25519 keys: pick another key, or use \"Create a ClearView key\".")
        }
        if let problem = header.unsupportedEncryption {
            throw SignInError.unsupportedKey("\(name) \(problem). Re-encrypt it with: ssh-keygen -p -f \(name)")
        }
        var section = file.privateSection
        if header.isEncrypted {
            guard let passphrase, !passphrase.isEmpty else { throw SignInError.passphraseNeeded(path: path) }
            section = try file.decrypt(passphrase: passphrase)
        }
        // checkint, checkint, key type, public key, private key (seed + public), comment, padding.
        var reader = SSHWireReader(section)
        guard let check1 = reader.uint32(), let check2 = reader.uint32() else {
            throw SignInError.unsupportedKey("\(name) could not be read as an Ed25519 key.")
        }
        guard check1 == check2 else { throw SignInError.wrongPassphrase(path: path) }
        guard reader.string() == "ssh-ed25519",
              let publicKey = reader.bytes(), publicKey.count == 32,
              let secret = reader.bytes(), secret.count == 64,
              let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: secret.prefix(32)),
              key.publicKey.rawRepresentation == publicKey
        else {
            throw SignInError.unsupportedKey("\(name) could not be read as an Ed25519 key.")
        }
        return key
    }
}

/// The parts of an `openssh-key-v1` file needed to unlock it.
struct OpenSSHKeyFile {
    let cipher: String
    let salt: Data
    let rounds: UInt32
    let privateSection: Data
    static let maxRounds: UInt32 = 10_000

    init?(_ text: String) {
        guard let raw = OpenSSHKeyHeader.decodeBody(text) else { return nil }
        var reader = SSHWireReader(raw)
        guard reader.skip(magic: Data("openssh-key-v1\0".utf8)),
              let cipher = reader.string(),
              let kdfName = reader.string(),
              let kdfOptions = reader.bytes(),
              reader.uint32() == 1,           // one key per file
              reader.bytes() != nil,          // public key
              let privateSection = reader.bytes()
        else { return nil }
        var options = SSHWireReader(kdfOptions)
        if kdfName == "bcrypt" {
            // ssh-keygen's default is 16 and people use up to a few hundred; a file asking for more is refused
            // rather than keeping a core busy for hours.
            guard let salt = options.bytes(), let rounds = options.uint32(), rounds > 0, rounds <= Self.maxRounds else { return nil }
            self.salt = salt
            self.rounds = rounds
        } else {
            self.salt = Data()
            self.rounds = 0
        }
        self.cipher = cipher
        self.privateSection = privateSection
    }

    /// bcrypt_pbkdf derives the AES key and IV; AES-CTR decrypts. A wrong passphrase shows as unequal checkints.
    func decrypt(passphrase: String) throws -> Data {
        let keyLength = cipher == "aes128-ctr" ? 16 : 32
        let ivLength = kCCBlockSizeAES128
        let pass = Array(passphrase.utf8), saltBytes = Array(salt)
        var derived = [UInt8](repeating: 0, count: keyLength + ivLength)
        _ = Self.hashReady
        guard citadel_bcrypt_pbkdf(pass, pass.count, saltBytes, saltBytes.count, &derived, derived.count, rounds) == 0 else {
            throw SignInError.unsupportedKey("The key could not be unlocked.")
        }
        let key = Array(derived[0..<keyLength]), iv = Array(derived[keyLength...])
        var cryptor: CCCryptorRef?
        guard CCCryptorCreateWithMode(CCOperation(kCCDecrypt), CCMode(kCCModeCTR), CCAlgorithm(kCCAlgorithmAES),
                                      CCPadding(ccNoPadding), iv, key, key.count, nil, 0, 0,
                                      CCModeOptions(kCCModeOptionCTR_BE), &cryptor) == kCCSuccess, let cryptor else {
            throw SignInError.unsupportedKey("The key could not be unlocked.")
        }
        defer { CCCryptorRelease(cryptor) }
        let input = Array(privateSection)
        var output = [UInt8](repeating: 0, count: input.count)
        var moved = 0
        guard CCCryptorUpdate(cryptor, input, input.count, &output, output.count, &moved) == kCCSuccess else {
            throw SignInError.unsupportedKey("The key could not be unlocked.")
        }
        return Data(output.prefix(moved))
    }

    /// bcrypt_pbkdf needs a SHA-512 function; give it CommonCrypto's, once.
    private static let hashReady: Bool = {
        citadel_set_crypto_hash_sha512 { output, input, length in
            _ = CC_SHA512(input, CC_LONG(length), output)
        }
        return true
    }()
}

/// The unencrypted header of an `openssh-key-v1` file: enough to know the key type and whether it is locked.
struct OpenSSHKeyHeader {
    let cipher: String
    let bcryptRounds: UInt32?
    let keyType: String

    var isEncrypted: Bool { cipher != "none" }

    /// What ClearView can unlock: aes-ctr with bcrypt (what ssh-keygen writes), any number of rounds.
    var unsupportedEncryption: String? {
        guard isEncrypted else { return nil }
        guard cipher == "aes256-ctr" || cipher == "aes128-ctr" else { return "is encrypted with \(cipher)" }
        guard bcryptRounds != nil else { return "is locked with an unknown method" }
        return nil
    }

    static func decodeBody(_ text: String) -> Data? {
        let body = text
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.hasPrefix("-----") && !$0.isEmpty }
            .joined()
        return Data(base64Encoded: body)
    }

    init?(_ text: String) {
        guard let raw = Self.decodeBody(text) else { return nil }
        var reader = SSHWireReader(raw)
        guard reader.skip(magic: Data("openssh-key-v1\0".utf8)),
              let cipher = reader.string(),
              let kdfName = reader.string(),
              let kdfOptions = reader.bytes(),
              reader.uint32() != nil,          // number of keys
              let publicBlob = reader.bytes()
        else { return nil }
        var blob = SSHWireReader(publicBlob)
        guard let keyType = blob.string() else { return nil }
        var options = SSHWireReader(kdfOptions)
        self.cipher = cipher
        self.bcryptRounds = kdfName == "bcrypt" && options.bytes() != nil ? options.uint32() : nil
        self.keyType = keyType
    }
}

/// Bounds-checked reader for SSH wire format (big-endian length-prefixed fields).
struct SSHWireReader {
    private let data: Data
    private var offset = 0

    init(_ data: Data) { self.data = Data(data) }

    mutating func skip(magic: Data) -> Bool {
        guard data.count >= magic.count, data.prefix(magic.count) == magic else { return false }
        offset = magic.count
        return true
    }

    mutating func uint32() -> UInt32? {
        guard data.count - offset >= 4 else { return nil }
        let value = data[offset..<offset + 4].reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        offset += 4
        return value
    }

    mutating func bytes() -> Data? {
        guard let length = uint32(), Int(length) <= data.count - offset else { return nil }
        let slice = data[offset..<offset + Int(length)]
        offset += Int(length)
        return Data(slice)
    }

    mutating func string() -> String? {
        bytes().flatMap { String(data: $0, encoding: .utf8) }
    }
}

// MARK: - Public keys, derived from the signing key

public enum SSHPublicKey {
    /// `ssh-ed25519 AAAA… comment`, built from the key that signs.
    public static func openSSH(_ key: Curve25519.Signing.PrivateKey, comment: String = "clearview") -> String {
        "\(String(openSSHPublicKey: NIOSSHPrivateKey(ed25519Key: key).publicKey)) \(comment)"
    }

    public static func openSSH(_ key: NIOSSHPrivateKey, comment: String = "clearview") -> String {
        "\(String(openSSHPublicKey: key.publicKey)) \(comment)"
    }
}

// MARK: - Passphrases: once per session, memory only

public actor PassphraseCache {
    private var byPath: [String: String] = [:]

    public init() {}

    public func passphrase(for path: String) -> String? { byPath[SSHPaths.expand(path)] }

    public func remember(_ passphrase: String, for path: String) { byPath[SSHPaths.expand(path)] = passphrase }

    public func forget(_ path: String) { byPath.removeValue(forKey: SSHPaths.expand(path)) }
}

// MARK: - ClearView's own key

/// ClearView's own key, kept in ClearView's private folder (never in `~/.ssh`). See docs/signin-privacy.md.
/// - With a Secure Enclave: a P-256 key that never leaves the chip; the sealed blob on disk is useless elsewhere.
/// - Without one: an Ed25519 key file, mode 0600.
public struct ClearViewKeyStore: Sendable {
    public enum Kind: String, Sendable { case secureEnclave, file }

    private let sealedBlobURL: URL
    private let keyFileURL: URL
    private let useSecureEnclave: Bool

    public init(baseDirectory: URL? = nil, useSecureEnclave: Bool = SecureEnclave.isAvailable) {
        let dir = ClearViewContainer.privateDirectory(overrideURL: baseDirectory)
        self.sealedBlobURL = dir.appendingPathComponent("clearview_key.secure-enclave")
        self.keyFileURL = dir.appendingPathComponent("clearview_key.ed25519")
        self.useSecureEnclave = useSecureEnclave
    }

    /// The kind this Mac makes wins, so a leftover key of the other kind is never used.
    public var existingKind: Kind? {
        let fm = FileManager.default
        let blob = fm.fileExists(atPath: sealedBlobURL.path), file = fm.fileExists(atPath: keyFileURL.path)
        if useSecureEnclave { return blob ? .secureEnclave : (file ? .file : nil) }
        return file ? .file : (blob ? .secureEnclave : nil)
    }

    public func load() throws -> NIOSSHPrivateKey {
        switch existingKind {
        case .secureEnclave:
            let blob = try Self.readOwnFile(sealedBlobURL)
            guard let key = try? SecureEnclave.P256.Signing.PrivateKey(dataRepresentation: blob)
            else {
                throw SignInError.unsupportedKey("This Mac cannot use the saved ClearView key (it was made on another Mac). Create a new one in Settings → Sign-in.")
            }
            return NIOSSHPrivateKey(secureEnclaveP256Key: key)
        case .file:
            let text = String(decoding: try Self.readOwnFile(keyFileURL), as: UTF8.self)
            return NIOSSHPrivateKey(ed25519Key: try SSHKeyFile.parseEd25519(text, path: keyFileURL.path, passphrase: nil))
        case nil:
            throw SignInError.unsupportedKey("No ClearView key yet. Create one in Settings → Sign-in.")
        }
    }

    public func publicKey() throws -> String {
        SSHPublicKey.openSSH(try load(), comment: "clearview")
    }

    /// Creates ClearView's key and returns its public key line. The new key is written under a temporary name,
    /// loaded to prove it works, and only then moved into place. A first key never overwrites anything; with
    /// `replacing`, the old key keeps working until the new one is in place.
    @discardableResult
    public func create(replacing: Bool = false) throws -> String {
        if existingKind != nil, !replacing { throw SignInError.unsupportedKey("A ClearView key already exists.") }
        let target = useSecureEnclave ? sealedBlobURL : keyFileURL
        let other = useSecureEnclave ? keyFileURL : sealedBlobURL
        let staging = target.appendingPathExtension("new")
        try? FileManager.default.removeItem(at: staging)

        let publicLine: String
        if useSecureEnclave {
            // On a Mac with a Secure Enclave a failure is reported; there is no silent fallback to a file.
            let key = try SecureEnclave.P256.Signing.PrivateKey()
            try writeExclusive(key.dataRepresentation, to: staging)
            guard let reread = try? SecureEnclave.P256.Signing.PrivateKey(dataRepresentation: Self.readOwnFile(staging)) else {
                try? FileManager.default.removeItem(at: staging)
                throw SignInError.unsupportedKey("The new ClearView key could not be read back.")
            }
            publicLine = SSHPublicKey.openSSH(NIOSSHPrivateKey(secureEnclaveP256Key: reread), comment: "clearview")
        } else {
            let pair = SSHKeyGenerator.generateEd25519(comment: "clearview")
            try writeExclusive(Data(pair.privateKeyPEM.utf8), to: staging)
            // Read back exactly as `load()` will read it once it is in place.
            let text = String(decoding: try Self.readOwnFile(staging), as: UTF8.self)
            publicLine = SSHPublicKey.openSSH(try SSHKeyFile.parseEd25519(text, path: staging.path, passphrase: nil), comment: "clearview")
        }

        // First key: refuse to overwrite whatever is at the final path. Replacement: atomic swap.
        let flags = replacing ? 0 : UInt32(RENAME_EXCL)
        guard renamex_np(staging.path, target.path, flags) == 0 else {
            let reason = String(cString: strerror(errno))
            try? FileManager.default.removeItem(at: staging)
            throw SignInError.unsupportedKey("Could not save the ClearView key: \(reason)")
        }
        // The new key is in place and wins; an old key of the other kind is removed if possible.
        try? FileManager.default.removeItem(at: other)
        return publicLine
    }

    /// Reads a key file only if it is a regular file (not a symlink), owned by this user, mode 0600. The checks
    /// and the read use one open file, so the file cannot be swapped between them.
    static func readOwnFile(_ url: URL) throws -> Data {
        let refused = SignInError.unsupportedKey("The ClearView key file is not the one ClearView made (wrong type, owner or permissions). Create a new ClearView key in Settings → Sign-in.")
        // Non-blocking, so a FIFO planted at the path cannot hang the open before it is refused.
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { throw refused }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var info = stat()
        guard fstat(fd, &info) == 0,
              (info.st_mode & S_IFMT) == S_IFREG,
              info.st_uid == getuid(),
              (info.st_mode & 0o777) == 0o600
        else { throw refused }
        return try handle.readToEnd() ?? Data()
    }

    private func writeExclusive(_ data: Data, to url: URL) throws {
        let fd = open(url.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
        guard fd >= 0 else {
            throw SignInError.unsupportedKey("Could not create the ClearView key: \(String(cString: strerror(errno)))")
        }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        guard fchmod(fd, 0o600) == 0 else { // whatever the umask
            throw SignInError.unsupportedKey("Could not create the ClearView key: \(String(cString: strerror(errno)))")
        }
        try handle.write(contentsOf: data)
        try handle.synchronize()
        try handle.close()
    }
}

// MARK: - Local network heads-up

public enum LocalNetwork {
    /// True for addresses that look like the local network (RFC 1918, link-local, `.local`), where macOS may
    /// ask to allow local network access. Advisory only.
    public static func looksLocal(_ host: String) -> Bool {
        let h = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if h.hasSuffix(".local") || h.hasPrefix("fe80:") { return true }
        let parts = h.split(separator: ".").compactMap { UInt8($0) }
        guard parts.count == 4, h.split(separator: ".").count == 4 else { return false }
        switch (parts[0], parts[1]) {
        case (10, _), (192, 168), (169, 254): return true
        case (172, 16...31): return true
        default: return false
        }
    }
}
