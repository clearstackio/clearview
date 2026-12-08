import Foundation
import Testing
@testable import ClearViewCore

@Suite("Local programs with a deadline", .serialized)
struct BoundedProcessTests {
    private func isAlive(_ pid: pid_t) -> Bool { kill(pid, 0) == 0 }

    @Test("Output and exit status come back when the program ends in time")
    func normalRun() throws {
        let result = try #require(BoundedProcess.run("/bin/sh", ["-c", "printf 'hello'; exit 3"], timeout: 5, maxBytes: 1_000))
        #expect(String(data: result.output, encoding: .utf8) == "hello")
        #expect(result.exitStatus == 3)
        #expect(!result.timedOut && !result.overflowed)
    }

    @Test("On a timeout, the program and every process it started are killed")
    func timeoutKillsChildren() throws {
        // The child sleeps far past the deadline and keeps standard output open, as a hung docker call would.
        let start = Date()
        let result = try #require(BoundedProcess.run("/bin/sh", ["-c", "sleep 30 & echo $!; wait"], timeout: 0.5, maxBytes: 1_000))
        #expect(result.timedOut)
        #expect(result.exitStatus == nil)
        #expect(Date().timeIntervalSince(start) < 5)
        let child = try #require(pid_t(String(decoding: result.output, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)))
        usleep(100_000)
        #expect(!isAlive(child))
    }

    @Test("A program that exits but leaves a child behind does not leave it running")
    func strayChildKilled() throws {
        let result = try #require(BoundedProcess.run("/bin/sh", ["-c", "sleep 30 >/dev/null & echo $!"], timeout: 5, maxBytes: 1_000))
        #expect(result.exitStatus == 0)
        let child = try #require(pid_t(String(decoding: result.output, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)))
        usleep(100_000)
        #expect(!isAlive(child))
    }

    @Test("A program that succeeds while a child it started still holds output open is not a timeout")
    func exitWithChildHoldingOutput() throws {
        let start = Date()
        let result = try #require(BoundedProcess.run("/bin/sh", ["-c", "sleep 30 & printf 'ok'; exit 0"], timeout: 5, maxBytes: 1_000))
        #expect(result.exitStatus == 0)
        #expect(!result.timedOut)
        #expect(String(data: result.output, encoding: .utf8) == "ok")
        #expect(Date().timeIntervalSince(start) < 2)
    }

    @Test("A program that succeeds while a child it started keeps writing is not a timeout")
    func exitWithChildStillWriting() throws {
        let start = Date()
        let result = try #require(BoundedProcess.run("/bin/sh", ["-c", "(while :; do echo x; sleep 0.01; done) & printf 'ok'; exit 0"],
                                                     timeout: 5, maxBytes: 1_000_000))
        #expect(result.exitStatus == 0)
        #expect(!result.timedOut && !result.overflowed)
        #expect(String(decoding: result.output, as: UTF8.self).contains("ok"))
        #expect(Date().timeIntervalSince(start) < 2)
    }

    @Test("A program that cannot start returns nothing")
    func missingProgram() {
        #expect(BoundedProcess.run("/nonexistent/clearview-test", [], timeout: 1, maxBytes: 10) == nil)
    }

    @Test("Output past the cap stops the program and keeps only the cap")
    func overflow() throws {
        let result = try #require(BoundedProcess.run("/bin/sh", ["-c", "yes"], timeout: 5, maxBytes: 10_000))
        #expect(result.overflowed)
        #expect(result.output.count == 10_000)
    }
}
