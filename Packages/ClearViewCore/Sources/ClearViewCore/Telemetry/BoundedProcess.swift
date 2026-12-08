import Foundation

/// Runs a local program with a deadline and an output cap, and leaves nothing behind. The program starts in its
/// own process group, so on a timeout, too much output, or when it ends, every process it started (a `docker`
/// call that hangs, a `Match exec` command in ~/.ssh/config) is killed with it, not only the program itself.
/// Only standard output is kept; standard input and standard error are /dev/null, and no other file of this app
/// is passed on.
enum BoundedProcess {
    struct Result {
        /// Standard output, up to the cap.
        let output: Data
        /// The exit status, when the program ended by itself within the deadline.
        let exitStatus: Int32?
        let timedOut: Bool
        let overflowed: Bool
    }

    static func run(_ executable: String, _ arguments: [String], timeout: TimeInterval, maxBytes: Int) -> Result? {
        var pipeFDs: [Int32] = [0, 0]
        guard pipe(&pipeFDs) == 0 else { return nil }
        let readFD = pipeFDs[0], writeFD = pipeFDs[1]
        guard let pid = spawn(executable, arguments, stdout: writeFD) else {
            close(readFD)
            close(writeFD)
            return nil
        }
        close(writeFD)

        // Monotonic: a clock change cannot stretch or cut the deadline.
        let deadline = DispatchTime.now().uptimeNanoseconds + UInt64(max(0, timeout) * 1_000_000_000)
        func remainingMs() -> Int32 {
            let now = DispatchTime.now().uptimeNanoseconds
            return now >= deadline ? 0 : Int32(min(Double(Int32.max), Double(deadline - now) / 1_000_000))
        }

        var output = Data()
        var exitStatus: Int32?
        var timedOut = false, overflowed = false
        var buffer = [UInt8](repeating: 0, count: 16_384)
        // Reads until standard output closes, the program itself exits (a child it left may keep the pipe open),
        // the deadline, or the cap. Waits in short steps so the program's exit is seen without waiting for EOF.
        reading: while true {
            let left = remainingMs()
            if left == 0 { timedOut = true; break }
            var poller = pollfd(fd: readFD, events: Int16(POLLIN), revents: 0)
            let ready = poll(&poller, 1, min(left, 50))
            if ready < 0 {
                if errno == EINTR { continue }
                break
            }
            if ready > 0 {
                let count = read(readFD, &buffer, min(buffer.count, maxBytes - output.count + 1))
                if count < 0 {
                    if errno == EINTR { continue }
                    break
                }
                if count == 0 { break } // every writer closed standard output
                output.append(contentsOf: buffer[0..<count])
                if output.count > maxBytes {
                    output = output.prefix(maxBytes)
                    overflowed = true
                    break
                }
            }
            // Also on readable steps: a child that keeps writing must not hide that the program itself has ended.
            if let status = exitedStatus(pid) {
                exitStatus = status
                // Stop what it left first, so the drain takes only what was already written.
                killpg(pid, SIGKILL)
                drain(readFD, into: &output, buffer: &buffer, maxBytes: maxBytes, overflowed: &overflowed)
                break
            }
        }
        close(readFD)

        // After EOF, wait (within the deadline) for the program to end by itself. It is never reaped before the
        // group is killed: until then its process group id cannot be reused, so killpg reaches only what it started.
        if exitStatus == nil, !timedOut, !overflowed {
            while remainingMs() > 0 {
                if let status = exitedStatus(pid) { exitStatus = status; break }
                usleep(5_000)
            }
            if exitStatus == nil { timedOut = true }
        }
        if overflowed { exitStatus = nil }
        killpg(pid, SIGKILL)
        var status: Int32 = 0
        while waitpid(pid, &status, 0) < 0, errno == EINTR {}
        return Result(output: output, exitStatus: exitStatus, timedOut: timedOut, overflowed: overflowed)
    }

    /// Starts the program in its own process group with standard output on `stdout`, /dev/null for input and
    /// errors, and no other inherited file. nil if any part of the setup fails: then nothing was started.
    private static func spawn(_ executable: String, _ arguments: [String], stdout: Int32) -> pid_t? {
        var actions: posix_spawn_file_actions_t?
        guard posix_spawn_file_actions_init(&actions) == 0 else { return nil }
        defer { posix_spawn_file_actions_destroy(&actions) }
        var attributes: posix_spawnattr_t?
        guard posix_spawnattr_init(&attributes) == 0 else { return nil }
        defer { posix_spawnattr_destroy(&attributes) }
        guard posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0) == 0,
              posix_spawn_file_actions_adddup2(&actions, stdout, 1) == 0,
              posix_spawn_file_actions_addopen(&actions, 2, "/dev/null", O_WRONLY, 0) == 0,
              posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_CLOEXEC_DEFAULT)) == 0,
              posix_spawnattr_setpgroup(&attributes, 0) == 0
        else { return nil }
        let argv = ([executable] + arguments).map { strdup($0) } + [nil]
        defer { argv.forEach { free($0) } }
        var pid: pid_t = 0
        guard posix_spawn(&pid, executable, &actions, &attributes, argv, environ) == 0 else { return nil }
        return pid
    }

    /// The program's exit status if it has ended, without reaping it.
    private static func exitedStatus(_ pid: pid_t) -> Int32? {
        var info = siginfo_t()
        guard waitid(P_PID, id_t(pid), &info, WEXITED | WNOWAIT | WNOHANG) == 0, info.si_pid == pid else { return nil }
        return info.si_code == CLD_EXITED ? info.si_status : -1
    }

    /// Takes what is already in the pipe, without waiting for more.
    private static func drain(_ fd: Int32, into output: inout Data, buffer: inout [UInt8], maxBytes: Int,
                              overflowed: inout Bool) {
        while true {
            var poller = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            guard poll(&poller, 1, 0) > 0 else { return }
            let count = read(fd, &buffer, min(buffer.count, maxBytes - output.count + 1))
            guard count > 0 else { return }
            output.append(contentsOf: buffer[0..<count])
            if output.count > maxBytes {
                output = output.prefix(maxBytes)
                overflowed = true
                return
            }
        }
    }
}
