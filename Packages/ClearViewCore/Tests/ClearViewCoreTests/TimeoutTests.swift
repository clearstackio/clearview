import Foundation
import Testing
@testable import ClearViewCore

@Suite("One owner for completion, timeout and cancellation")
struct TimeoutTests {
    /// Counts how often an operation started; it ignores cancellation, as Citadel's awaits do.
    private actor Starts {
        var count = 0
        func add() { count += 1 }
    }

    @Test("A result within the deadline comes back")
    func completes() async throws {
        #expect(try await withTimeout(2) { 42 } == 42)
    }

    /// Holds an operation suspended, ignoring cancellation, until the test lets it go.
    private final class Gate: @unchecked Sendable {
        private let lock = NSLock()
        private var waiting: CheckedContinuation<Void, Never>?
        private var opened = false
        func wait() async {
            await withCheckedContinuation { continuation in
                lock.lock()
                if opened { lock.unlock(); continuation.resume(); return }
                waiting = continuation
                lock.unlock()
            }
        }
        func open() {
            lock.lock()
            opened = true
            let continuation = waiting
            waiting = nil
            lock.unlock()
            continuation?.resume()
        }
    }

    @Test("An operation past the deadline reports a timeout while it is still suspended")
    func timesOut() async {
        let gate = Gate()
        // If withTimeout ever waited for abandoned work, this releases it so the test fails instead of hanging.
        let fallback = Task {
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            Issue.record("withTimeout waited for an operation that ignored cancellation")
            gate.open()
        }
        defer { fallback.cancel() }
        await #expect(throws: SSHTransportError.timeout) {
            _ = try await withTimeout(0.2) {
                await gate.wait() // does not react to cancellation, as Citadel's awaits do not
                return 1
            }
        }
        gate.open() // only now does the abandoned operation finish; its late result is dropped
    }

    @Test("A cancelled caller gets cancellation at once, never a timeout or a late result")
    func cancelledReportsCancellation() async {
        let start = Date()
        let task = Task {
            try await withTimeout(10) {
                try? await Task.sleep(for: .seconds(30))
                return 1
            }
        }
        try? await Task.sleep(for: .milliseconds(50))
        task.cancel()
        let result = await task.result
        // Far from the 10 s timeout, with room for a slow CI runner (an Intel runner took 0.99 s here).
        #expect(Date().timeIntervalSince(start) < 5)
        guard case .failure(let error) = result else {
            Issue.record("a cancelled run returned a value")
            return
        }
        #expect(error is CancellationError)
    }

    @Test("A caller cancelled before the run starts never starts the operation")
    func cancelledBeforeStart() async {
        let starts = Starts()
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await withTimeout(1) {
                await starts.add()
                return 1
            }
        }
        let result = await task.result
        guard case .failure(let error) = result else {
            Issue.record("expected cancellation")
            return
        }
        #expect(error is CancellationError)
        try? await Task.sleep(for: .milliseconds(50))
        #expect(await starts.count == 0)
    }
}
