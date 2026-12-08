@preconcurrency import Citadel
import NIO
import Testing
@testable import ClearViewCore

@Suite("Output size budget")
struct BoundedOutputTests {
    private func stream(_ chunks: [ExecCommandOutput]) -> AsyncThrowingStream<ExecCommandOutput, Error> {
        AsyncThrowingStream { continuation in
            for chunk in chunks { continuation.yield(chunk) }
            continuation.finish()
        }
    }

    private func bytes(_ count: Int) -> ByteBuffer { ByteBuffer(repeating: 0x41, count: count) }

    @Test("Standard output is returned whole, and standard error is dropped")
    func normalOutput() async throws {
        let text = try await BoundedOutput.collect(stream([.stdout(ByteBuffer(string: "cpu: 4\n")),
                                                           .stderr(ByteBuffer(string: "warning\n")),
                                                           .stdout(ByteBuffer(string: "mem: 8\n"))]))
        #expect(text == "cpu: 4\nmem: 8\n")
    }

    @Test("Too much standard output, or a flood on standard error, stops the read")
    func overBudget() async {
        await #expect(throws: BoundedOutput.TooLarge.self) {
            _ = try await BoundedOutput.collect(self.stream([.stdout(self.bytes(600)), .stdout(self.bytes(600))]),
                                                stdoutLimit: 1_000, totalLimit: 5_000)
        }
        await #expect(throws: BoundedOutput.TooLarge.self) {
            _ = try await BoundedOutput.collect(self.stream([.stdout(self.bytes(10)), .stderr(self.bytes(6_000))]),
                                                stdoutLimit: 1_000, totalLimit: 5_000)
        }
    }

    @Test("A multi-byte character split across chunks survives")
    func splitCharacter() async throws {
        let euro = Array("€".utf8) // three bytes
        let text = try await BoundedOutput.collect(stream([.stdout(ByteBuffer(bytes: euro[..<1])),
                                                           .stdout(ByteBuffer(bytes: euro[1...]))]))
        #expect(text == "€")
    }
}
