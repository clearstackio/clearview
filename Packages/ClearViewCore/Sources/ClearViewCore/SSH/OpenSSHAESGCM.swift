@preconcurrency import Citadel
import NIO
@preconcurrency import NIOSSH

/// Remove when SwiftNIO SSH can negotiate OpenSSH AES-GCM without a shared MAC (apple/swift-nio-ssh#236).
/// The advertised MAC names are compatibility values. AES-GCM still authenticates every packet itself.
final class OpenSSHAESGCM: NIOSSHTransportProtection {
    // This configuration only exposes the immutable bundled cipher types. It never opens a connection.
    nonisolated(unsafe) private static let bundledSchemes = SSHClientConfiguration(
        userAuthDelegate: SSHAuthenticationMethod.passwordBased(username: "", password: ""),
        serverAuthDelegate: SSHHostKeyValidator.trustedKeys([])
    ).transportProtectionSchemes

    static let cipherName = "aes256-gcm@openssh.com"
    static let cipherBlockSize = 16
    static let macNames = ["hmac-sha2-256", "hmac-sha2-256-etm@openssh.com", "hmac-sha2-512-etm@openssh.com"]

    static let algorithms: SSHAlgorithms = {
        var algorithms = SSHAlgorithms()
        // SwiftNIO SSH advertises one MAC list for all ciphers. Only extend it for the AEAD-only defaults.
        guard bundledSchemes.allSatisfy({ $0.macNames.isEmpty }) else { return algorithms }
        algorithms.transportProtectionSchemes = .replace(with: bundledSchemes.map { scheme in
            scheme.cipherName == cipherName ? OpenSSHAESGCM.self : scheme
        })
        return algorithms
    }()

    private static func bundledCipher() throws -> NIOSSHTransportProtection.Type {
        guard let cipher = bundledSchemes.first(where: { $0.cipherName == cipherName }) else {
            throw SSHTransportError.connectionFailed("The SSH library does not provide \(cipherName).")
        }
        return cipher
    }

    private let cipher: NIOSSHTransportProtection

    static func keySizes(forMac _: String?) throws -> ExpectedKeySizes {
        try bundledCipher().keySizes(forMac: nil)
    }

    init(initialKeys: NIOSSHSessionKeys, mac _: String?) throws {
        cipher = try Self.bundledCipher().init(initialKeys: initialKeys, mac: nil)
    }

    var macBytes: Int { cipher.macBytes }

    func updateKeys(_ newKeys: NIOSSHSessionKeys) throws {
        try cipher.updateKeys(newKeys)
    }

    func decryptFirstBlock(_ source: inout ByteBuffer) throws {
        try cipher.decryptFirstBlock(&source)
    }

    func decryptAndVerifyRemainingPacket(_ source: inout ByteBuffer, sequenceNumber: UInt32) throws -> ByteBuffer {
        try cipher.decryptAndVerifyRemainingPacket(&source, sequenceNumber: sequenceNumber)
    }

    func encryptPacket(_ packet: NIOSSHEncryptablePayload, to outboundBuffer: inout ByteBuffer, sequenceNumber: UInt32) throws {
        try cipher.encryptPacket(packet, to: &outboundBuffer, sequenceNumber: sequenceNumber)
    }
}
