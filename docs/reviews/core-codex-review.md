# Review: core-codex-review

- Reviewer: Codex (`codex exec --sandbox read-only`, `CODEX_HOME=~/.codex.CS`), told not to read ~/.ssh, ~/Library,
  build/ or anything outside the repository.
- Scope: (A) the change on top of `940f851`: `BoundedOutput` (SSH output read with a budget), `BoundedProcess` (local
  programs in their own process group, used by the This Mac script and `ssh -G`), `withTimeout` (one owner for
  completion, timeout and cancellation); (B) the whole of `Packages/ClearViewCore`, which had not had a Codex review
  since the Sign-in & Privacy fixes and the jump host (decisions.md, open work 1).

## Rounds

| Round | Verdict | Blocking findings (P1/P2) |
| --- | --- | --- |
| 1 | A: PASS WITH CHANGES, B: FAIL | A: 3 P2; B: 1 P1, 3 P2 |
| 2 | PASS WITH CHANGES | 3 P2 |
| 3 | PASS WITH CHANGES | 2 P2 |
| 4 | PASS WITH CHANGES | 0 (1 P3, fixed: the links in this record) |

## Outcome

Fixed:

- Local programs: a monotonic deadline; the program's own exit is seen on every read step, also while a child it
  left keeps writing, and the group is killed before the pipe is drained; every `posix_spawn` setup step is checked.
- Key unlocking runs inside the poll's one deadline, each key raced against it, with the fence checked after each.
- Pooled sessions are keyed on the bytes of known_hosts (SHA-256), with "absent" and "unreadable" kept apart by the
  same rule as the trust check, so a replacement that keeps the file's date still closes them.
- `ssh -G` for a jump host gets the ProxyJump user and port as `-l` and `-p`, so `Match user` rules apply.
- Tests: an operation that ignores cancellation (as Citadel's awaits do), with a fallback so the test fails instead
  of hanging; a child holding or writing standard output; a program that cannot start; a `Match user` rule.

Recorded, not fixed (decisions.md, open work 4; both need a Citadel change):

- Round 1's P1: an agent probe that passed its last fence check just before agents were switched off can still be
  sent while its channel opens. Codex rated it a P2 in round 2: the result is dropped and nothing more is sent.
- The output budget applies as chunks are read; Citadel's queue in front of it is unbounded until the connection
  closes.

## Round 4 answer

**PASS WITH CHANGES**

- **P3 — Broken source links in the new review record.** On GitHub, links like `SSHConnectionPool.swift:478` resolve to filenames that include `:478`. Replace the line suffixes in the link targets with `#L478`-style anchors. [core-codex-review.md:42](core-codex-review.md#L42)

The `known_hosts` read distinguishes absence from permission errors, `BoundedProcess` signals the group before draining, and the link from `decisions.md` resolves. Static review only. `git diff --check` passed, and I did not rerun the 88 tests.

## Round 3 answer

**PASS WITH CHANGES**

- **P2** [SSHConnectionPool.swift:478](../../Packages/ClearViewCore/Sources/ClearViewCore/SSH/SSHConnectionPool.swift#L478) — If the directory containing a previously absent `known_hosts` becomes unsearchable, `fileExists` still returns `false`. A pooled session authenticated by a pin can then keep running even though a fresh handshake would refuse the read error. Read directly and classify only a no-such-file error as absent, using the same rule as the handshake.
- **P2** [BoundedProcess.swift:68](../../Packages/ClearViewCore/Sources/ClearViewCore/Telemetry/BoundedProcess.swift#L68) — After observing a successful leader exit, `drain` still accepts new bytes from a live child. A fast writer can exhaust the cap and erase the successful exit status. Kill the process group before draining and bound the drain to bytes already buffered.
- **P3** [docs/decisions.md:116](../../docs/decisions.md#L116) — The new Codex review link points to a file missing from the target tree. Link the actual review record or remove the link.

Static review only. I checked the per-key timeout and fence, the timeout test’s fallback release, and the revised opt-out wording. I did not rerun the tests.

## Round 2 answer

**PASS WITH CHANGES.** Static review of `HEAD` → `a726b57a`; the working files match the target tree. `git diff --check` passed. I did not rerun the 87 tests or inspect Citadel’s source outside the repository.

- **P2 — The poll can still wait past its deadline while unlocking keys.** An uncached, high-round bcrypt key can outlast the poll timeout. The caller waits for the detached unlock and can start unlocking the jump key before checking the deadline or fence. Race key preparation against the absolute deadline and cancellation, and check again between keys. Discard late results. [SSHConnectionPool.swift:339](../../Packages/ClearViewCore/Sources/ClearViewCore/SSH/SSHConnectionPool.swift#L339)
- **P2 — The pool can reuse a session after a `known_hosts` read failure.** A pinned host can connect while the file is absent. If the file is then created without read permission, both states produce the same `nil` digest, so the pool reuses a session that a fresh handshake would refuse. A stable same-timestamp replacement with readable bytes is caught. Distinguish absence from read failure, and derive the session identity and both trust checks from the same file snapshot. [SSHConnectionPool.swift:124](../../Packages/ClearViewCore/Sources/ClearViewCore/SSH/SSHConnectionPool.swift#L124) · [SSHConnectionPool.swift:470](../../Packages/ClearViewCore/Sources/ClearViewCore/SSH/SSHConnectionPool.swift#L470)
- **P2 — Active stdout can still hide the leader’s exit.** The new test covers a silent child holding the pipe open. A child that keeps stdout readable takes the `continue` path and can run the reader into its deadline or cap after the leader has succeeded. Check the leader even on readable iterations, then stop the group and drain pending bytes. [BoundedProcess.swift:42](../../Packages/ClearViewCore/Sources/ClearViewCore/Telemetry/BoundedProcess.swift#L42)
- **P3 — The timeout regression test can hang on the regression it targets.** If the wrapper starts waiting for cancelled work to finish, the test never reaches `gate.open()`. Add an independent fallback release and fail explicitly if it was needed. [TimeoutTests.swift:44](../../Packages/ClearViewCore/Tests/ClearViewCoreTests/TimeoutTests.swift#L44)

The monotonic clock, spawn return checks, and ProxyJump `-l`/`-p` forwarding check out. The Citadel queue remains a **P2**: the limits apply on consumption, so a hard memory cap requires enforcement at channel ingress. I’d also rate the documented opt-out window **P2** given the final fence and discarded results. The rationale needs one correction: the exec request can be **sent after opt-out** while the channel opens. A strict cutoff needs a fence at request enqueue. [BoundedOutput.swift:19](../../Packages/ClearViewCore/Sources/ClearViewCore/SSH/BoundedOutput.swift#L19) · [signin-privacy.md:174](../../docs/signin-privacy.md#L174)

## Round 1 answer

## A. Uncommitted change — PASS WITH CHANGES

- **P2 — The output budget starts after Citadel queues the data.** If a server sends faster than the collector runs, pending stdout and stderr can exceed 1 MiB before ClearView detects overflow and closes the connection. Enforce the combined budget in the SSH channel handler before enqueueing. Add a transport test that verifies overflow closes the connection. This is the remaining gap documented in open work 4. [BoundedOutput.swift](../../Packages/ClearViewCore/Sources/ClearViewCore/SSH/BoundedOutput.swift#L4)
- **P2 — A successful child can be reported as timed out.** If the leader exits successfully while a helper still holds stdout open, the code waits for pipe EOF until the deadline and skips reading the leader’s exit status. A wall-clock adjustment can also extend the deadline. Use a monotonic deadline, observe leader exit during the read loop, and kill the group before reaping the leader. Add a test where the helper inherits stdout. [BoundedProcess.swift](../../Packages/ClearViewCore/Sources/ClearViewCore/Telemetry/BoundedProcess.swift#L47)
- **P2 — Spawn setup can fail without aborting the launch.** If allocating an attribute or adding a file action fails, setup continues without establishing the intended descriptor and process-group guarantees. Check every setup result, close both pipe ends on failure, and destroy only initialized objects. [BoundedProcess.swift](../../Packages/ClearViewCore/Sources/ClearViewCore/Telemetry/BoundedProcess.swift#L23)
- **P3 — The timeout test misses an operation that stays suspended after cancellation.** Its sleep wakes as soon as it is cancelled. Use a continuation controlled by the test and assert that the caller receives the timeout before releasing the operation. [TimeoutTests.swift](../../Packages/ClearViewCore/Tests/ClearViewCoreTests/TimeoutTests.swift#L18)

## B. Full package — FAIL

- **P1 — An agent probe can be sent after opt-out.** A poll can pass the fence check, then the user can switch collection off while Citadel is opening the exec channel. The eventual request can still carry the old agent script. The later fence check only discards its result. Serialize fence invalidation with the actual SSH request enqueue, and use the same mechanism for the jump host’s `direct-tcpip` request. Test revocation while channel opening is suspended. [SSHConnectionPool.swift](../../Packages/ClearViewCore/Sources/ClearViewCore/SSH/SSHConnectionPool.swift#L305)
- **P2 — A pooled session can survive a `known_hosts` revocation.** Replacing the file with a managed copy that preserves its modification time can leave the old session eligible for reuse. Invalidate on a verified file version or content change, and test replacement with the same timestamp. [SSHConnectionPool.swift](../../Packages/ClearViewCore/Sources/ClearViewCore/SSH/SSHConnectionPool.swift#L262)
- **P2 — Key unlocking sits outside the connection deadline.** A cold bcrypt unlock can consume the poll budget, after which SSH still gets the full pre-unlock allowance. Carry one absolute deadline through both credential loads and both hops. Reject late unlock results for a cancelled or superseded attempt. [SSHConnectionPool.swift](../../Packages/ClearViewCore/Sources/ClearViewCore/SSH/SSHConnectionPool.swift#L331)
- **P2 — Jump import applies explicit user and port too late.** With `ProxyJump admin@bastion:2200`, a `Match user admin` rule can select a different jump identity or hostname. The second `ssh -G` resolves using the alias defaults and only then overlays the explicit values. Pass them to that invocation as `-l` and `-p`. [SSHKeyTools.swift](../../Packages/ClearViewCore/Sources/ClearViewCore/Security/SSHKeyTools.swift#L156)

I found no path from host names, user text, or server output into a remote shell command. The working-tree package files matched `70bb8d0`. This was a static review. I inspected the tests and did not run them.
