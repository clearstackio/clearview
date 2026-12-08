import Foundation

/// Runs `operation` for at most `seconds`. Completion, the timeout and the caller's cancellation all end the run
/// through one owner, so exactly one of them decides what the caller gets: a cancelled run reports cancellation,
/// never a timeout or a late result, and a result that comes after the timeout is dropped. The operation is not
/// started if the run already ended; when the run ends, the operation and the timer are cancelled. Citadel's own
/// awaits ignore cancellation, so the caller still closes the connection an abandoned operation was using.
func withTimeout<T: Sendable>(_ seconds: TimeInterval,
                              operation: @escaping @Sendable () async throws -> T) async throws -> T {
    guard seconds > 0.05 else { throw SSHTransportError.timeout }
    try Task.checkCancellation()
    let run = TimedRun<T>()
    return try await withTaskCancellationHandler {
        try await withCheckedThrowingContinuation { continuation in
            run.attach(continuation)
            run.start {
                Task {
                    guard !run.isFinished else { return }
                    do { run.finish(.success(try await operation())) } catch { run.finish(.failure(error)) }
                }
            }
            run.start {
                Task {
                    try? await Task.sleep(for: .seconds(seconds))
                    if !Task.isCancelled { run.finish(.failure(SSHTransportError.timeout)) }
                }
            }
        }
    } onCancel: {
        run.finish(.failure(CancellationError()))
    }
}

/// The one owner of how a timed run ends. The first `finish` wins: it resumes the caller once (now, or when the
/// caller starts waiting) and cancels the work and the timer; every later `finish` is ignored.
private final class TimedRun<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var outcome: Result<T, Error>?
    private var continuation: CheckedContinuation<T, Error>?
    private var tasks: [Task<Void, Never>] = []

    var isFinished: Bool { lock.withLock { outcome != nil } }

    func attach(_ continuation: CheckedContinuation<T, Error>) {
        lock.lock()
        if let outcome {
            lock.unlock()
            continuation.resume(with: outcome)
            return
        }
        self.continuation = continuation
        lock.unlock()
    }

    /// Starts a task only while the run is still going; a task started later is cancelled by `finish`.
    func start(_ make: () -> Task<Void, Never>) {
        lock.lock()
        defer { lock.unlock() }
        guard outcome == nil else { return }
        tasks.append(make())
    }

    func finish(_ result: Result<T, Error>) {
        lock.lock()
        guard outcome == nil else {
            lock.unlock()
            return
        }
        outcome = result
        let waiting = continuation, running = tasks
        continuation = nil
        tasks = []
        lock.unlock()
        running.forEach { $0.cancel() }
        waiting?.resume(with: result)
    }
}
