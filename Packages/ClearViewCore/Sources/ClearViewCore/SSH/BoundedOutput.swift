@preconcurrency import Citadel
import NIO

/// Reads one command's output with one budget for everything the server sends, standard error included.
/// Citadel queues a channel's output in an unbounded stream, and its public API gives no way to stop a channel's
/// input, so the budget is checked as each chunk is taken from that stream. On overflow the read stops at once and
/// the caller closes the whole connection, which stops the data at the socket; at most what was already queued is
/// held until then.
enum BoundedOutput {
    /// What a probe may return on standard output.
    static let stdoutLimit = 512 * 1024
    /// Everything a command may send, both streams together (standard error is read and dropped).
    static let totalLimit = 1024 * 1024

    struct TooLarge: Error {}

    /// The command's standard output as text. Throws `TooLarge` past either limit, or the stream's own error
    /// (for example a non-zero exit).
    static func collect<S: AsyncSequence>(_ chunks: S, stdoutLimit: Int = stdoutLimit,
                                          totalLimit: Int = totalLimit) async throws -> String
        where S.Element == ExecCommandOutput {
        var stdout = ByteBuffer()
        var total = 0
        for try await chunk in chunks {
            switch chunk {
            case .stdout(let buffer):
                total += buffer.readableBytes
                guard total <= totalLimit, stdout.readableBytes + buffer.readableBytes <= stdoutLimit else { throw TooLarge() }
                stdout.writeImmutableBuffer(buffer)
            case .stderr(let buffer):
                total += buffer.readableBytes
                guard total <= totalLimit else { throw TooLarge() }
            }
        }
        return String(buffer: stdout)
    }
}
