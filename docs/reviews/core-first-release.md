# Review: core-first-release

- Reviewer: Claude (Claude Code review subagents, agent-skills:code-reviewer, read-only, told not to read
  ~/.ssh, ~/Library or anything outside the repository). The owner approved a Claude self-review for this commit
  ("self review") because every outside reviewer was out of quota: Codex (~/.codex.CS out of credits, ~/.codex at
  its usage limit until 2026-12-12) and agy (Gemini quota, about 140 hours).
- Change: the whole Swift package `Packages/ClearViewCore/` (SSH pool and jump hosts, sign-in, host-key trust,
  telemetry scripts and parsers, models, polling, tests).
- Asked to check: command injection, host-key bypass, secret leakage, parser crashes or unbounded work on hostile
  server output, Swift 6 concurrency, code that contradicts docs/signin-privacy.md, docs/architecture.md and
  SECURITY.md, and tests that do not test what they claim.

## Rounds

| Round | Verdict | Blocking findings (P1/P2) |
| --- | --- | --- |
| 1 | FAIL | 10 (1 P1) |
| 2 | PASS WITH CHANGES | 3 |
| 3 | PASS WITH CHANGES | 1 |
| 4 | PASS | 0 |

## Outcome

Fixed:
- P1, remote crash: unchecked UInt64 arithmetic on server output (df sizes on Linux and macOS, Linux CPU tick
  sums). Lines that overflow are now skipped. The new test crashes the run (signal 5) with either bug put back.
- Output framing: `@@BEGIN`/`@@END` must be whole lines (the last `@@END` counts); section headers must be
  `@@[A-Z0-9_]+`; a repeated section is ignored; sections are capped (400 lines, 4,000 for `DF`).
- Non-finite numbers: `nan`/`inf` from a server are not values; history and the widget snapshot save them as
  strings instead of failing every later save.
- A failed command closes the pooled session only if it is still the one it used; a session stored by another
  call while connecting is kept if valid, otherwise replaced in one step and closed (rounds 2 to 4).
- Pooled sessions are tied to known_hosts' modification date (symlinks followed), so a new `@revoked` line
  closes the open session. Tested: without the fix, a command ran after the key was revoked.
- Key files are read only if the file they point to is regular and at most 64 KiB (a FIFO or device would block);
  symlinked keys work; the unlocked-key cache is keyed by the resolved path.
- Remote script: `find … -exec ls -t {} +` (no stray `ls` of the home folder when there are no Codex sessions);
  MCP config files up to 8 MiB are read whole (Claude Code's `~/.claude.json` is often over 64 KB).
- Repeated `agent:` lines are ignored; marker and header lines tolerate trailing spaces and a BOM.

Not fixed in this commit, recorded (none is a crash or a leak):
- Key unlock (bcrypt) runs outside the poll deadline, and `pollAll` waits for the slowest host.
- This Mac's collection blocks a cooperative thread (semaphore, `Process`, file scans each poll).
- Three weak privacy tests (agents-switch test is vacuous; passphrase cache test only tests a dictionary;
  MCPITEM column 4 test uses input the script never emits). The fuzz test does not cover Windows,
  SSHConfigImporter, KnownHostsFile or OpenSSHKeyFile.
- Already open in docs/decisions.md: the 512 KiB cap is checked after Citadel buffers output; cancellation
  ownership in runWithTimeout; the This Mac watchdog stops only the shell; two app copies can both write
  hosts.json.
- Round 1 P3s left as they are, except the stale "zero subprocesses" comment, which was corrected. The PORTMAP
  `docker ps` command missing from SECURITY.md goes in a docs follow-up.

## Round 4 answer

**Verdict: PASS**

I found no P1 or P2 issues. I read the code only and did not build or run tests.

**1. `execute` race handling (SSHConnectionPool.swift:286-298)**
- **No leak.** Each connection is closed on every exit path. A superseded fence closes it (283), a kept valid session closes the new one (291), and a replaced entry is closed (297).
- **No close of a valid session in use.** Line 289 keeps any session that is valid and still stored. `updateValue` runs with no `await` between the read and the write, so no other call can slip in. The only session closed at 297 is one that is stale, mismatched or disconnected.
- **`client` is correct in both branches.** The first branch uses `other`'s client and the second uses the new connection's. The catch blocks compare identity with `===` in `closeAndRemove(hostID:ifUsing:)` (450). The guard and the removal in that method run with no suspension between them, so a newer session is never closed by an older call's failure.

Remaining edge cases, none blocking:
- **P3, SSHConnectionPool.swift:289-297.** The `configHash` includes the `known_hosts` modification time, which does not bump the fence. Suppose call A holds a newer-hash session and call B finished connecting under the older hash. B then replaces A's session and closes it, and A's in-flight command fails. The next call reconnects. This is self-healing and cannot leak.
- **P3, SSHConnectionPool.swift:272-278.** `closeAndRemove` at 273 suspends. Another call may store a session during that gap, and line 277 then reuses it without re-checking `configHash` and `stamp`. The fence guard at 300 catches a stamp mismatch. Only the `known_hosts`-hash case is uncovered, and it self-heals on the next call.

**2. `signInOffer` (SSHConnectionPool.swift:403-411)**
- The read at 404 and the write at 411 both use the same `cacheKey`, and `modified` comes from the same resolved path.
- If the file changes between reading `modified` and loading the key, the stored date is older than the key. That causes a harmless reload next time, not a stale hit.
- There is no `modified` for an unreadable file, so nothing is cached in that case.

**3. `splitSections` (TelemetryParser.swift:232-247)**
- Headers are matched on the trimmed string, while data lines keep their original text with only `\r` stripped. That is correct.
- **P3, TelemetryParser.swift:236-243.** A BOM on a non-header line, such as `\u{FEFF}H:host` before the first `@@`, is not stripped. The `H:` prefix match then fails for that line. This only matters if `framedBody` leaves a leading BOM in place, which I did not check.

## Round 3 answer

**Verdict: PASS WITH CHANGES.** I read the code only and did not run the tests.

1. **P2 — `SSH/SSHConnectionPool.swift:288-289`: the new close-the-other-session fix can still leak a session.**
   - `CitadelSSHConnectionPool` is an actor, and `await other.connection.close()` suspends it between `sessions.removeValue` and `sessions[host.id] = ...`.
   - A third call for the same host can finish connecting during that suspension and store its session. Line 289 then overwrites it without closing it, so the leak is back.
   - Fix: swap the entry first, then close the old one.
     ```swift
     let previous = sessions.updateValue(PooledSession(...), forKey: host.id)
     if let previous { await previous.connection.close() }
     ```
   - There is no suspension between the two writes, so nothing can slip in.
   - There is a second, smaller problem on the same lines. The session being closed may be running another call's command right now, and that command fails with a spurious transport error. It would be better to keep the stored session when it is still valid (same `configHash` and `stamp`, and connected) and close the newly made connection instead.

2. **P3 — `Telemetry/TelemetryParser.swift:236-237`: section headers are not as tolerant as the markers.**
   - `framedBody` now accepts `@@BEGIN ` and `@@END ` with trailing spaces or a BOM. `splitSections` trims only `\r`, so a header such as `@@DF ` fails `isSectionName`.
   - That line becomes a data line in the previous section, and the real section is lost.
   - This matters only if some shell or PowerShell script emits padded section headers. I found none. The PowerShell/Windows adapter I looked at (`MetricsAdapter`) doesn't use `splitSections`. If you want consistency, trim headers the same way.

3. **P3 — `SSH/SSHConnectionPool.swift:445-446` and `:392-394`: the key cache is keyed by the unresolved path and the file's modification date only.**
   - If a symlink is retargeted to a different key file with an identical modification date (for example after `cp -p`), the cache returns the old key.
   - This is very unlikely. Including the resolved path in the cache key would close it.

Items 1, 4 and the rest of 5 check out.
- **`readKeyText`** (`Security/SignIn.swift:97-105`) resolves the link, then checks type and size, and reads the resolved path. Dangling links and loops return nil. Between the check and the read, the target could be swapped for a FIFO. A local attacker would need write access to the key directory, so I'd leave it.
- **`parseCapabilities`** (`Telemetry/EcosystemTelemetry.swift:65-68`) now ignores repeated `agent:` lines, and the boolean cases are idempotent.
- **`framedBody`** (`Telemetry/TelemetryParser.swift:219-228`) and `maxLines(for:)` are correct. Hostile output is still capped by the 512 KiB response limit. I did not check whether `parseDF` copes with 4,000 lines.
- **`keyFileReads`** covers a symlink, a FIFO and an oversized file. It has no case for a symlink to a FIFO or a dangling link. That is optional.

## Round 2 answer

**Verdict: PASS WITH CHANGES.** I found no P1s. All seven round 1 fixes are present and correct. Finding 1 is a regression from fix 5 that I would fix before merge. I read the code only and did not run the tests.

What I checked per fix:
- **Fix 1 (checked arithmetic):** No unchecked `+`, `*` or `-` on server integers remains in `Telemetry/`. The `&+=` in `parseDiskIO`, `parseNetDev` and `parseNetstat` wraps and cannot trap. Every subtraction is guarded by a `>=` check. The docker-ps port range is bounded, and `split("-")` removes minus signs, so `high - low` cannot overflow.
- **Fix 2 (framing):** `framedBody`, `splitSections`, the repeated-section rule and the 400-line cap behave as described. No script prints a section header twice outside an if/else.
- **Fix 3 (non-finite numbers):** Old files still decode. The tolerant decoder only changes how strings are read, and numeric JSON still decodes as before. `HostConfig` storage is untouched.
- **Fix 4 (`ifUsing`):** The identity check is correct. See finding 3 for a case it does not cover.
- **Fix 7 (remote script):** The MCP discovery only prints `MCPITEM` lines, at most 25 per source. The 400-line cap therefore does not truncate config files.

**Findings**

1. **P2, `Security/SignIn.swift:97-102` (`readKeyText`) rejects symlinked key files.** `FileManager.attributesOfItem(atPath:)` uses `lstat`, so a symlink reports `.typeSymbolicLink` and fails the `.typeRegular` check.
   - Scenario: `~/.ssh/id_ed25519` is a symlink into a dotfiles repo. `loadEd25519` throws `keyFileMissing`, and `isLocked` returns false, so the UI wrongly shows the key as unlocked.
   - Fix: resolve first with `URL(fileURLWithPath: path).resolvingSymlinksInPath().path`, then check type and size. Or open the file and use `fstat` on the descriptor, which also removes the check-then-read race.
   - The same `lstat` call at `SSH/SSHConnectionPool.swift:389` makes the `unlockedKeys` cache key on the link's mtime, not the target's.

2. **P2, `SSH/SSHConnectionPool.swift:441` (`modificationDate(of:)`) misses edits when `known_hosts` is a symlink.** It also uses `attributesOfItem`, so it returns the link's mtime. If `~/.ssh/known_hosts` is a symlink, a new `@revoked` line in the target does not change the hash, and the pooled session stays open. This defeats fix 6 for those users. Resolve the symlink first.
   - Side effect to be aware of: any ssh use that appends to `known_hosts` now closes every pooled session at the next poll, and all hosts reconnect together. It is correct but noisy (P3).

3. **P2, `SSH/SSHConnectionPool.swift:286` leaks a connection if two executes on one host overlap.** The assignment overwrites `sessions[host.id]` without closing a session that was stored while this call was connecting (actor reentrancy at `connect`). Fix 4 now refuses to close a client that is no longer pooled, so the overwritten client is never closed. A later command failure on that client will not close it either.
   - Confidence is medium. It matters only if the poller can run two executes for the same host at once. `NodePoller.swift:160-177` makes sequential calls, but I did not verify that polls cannot overlap across fence generations.
   - Fix: before storing, `if let old = sessions[host.id] { await old.connection.close() }`, or close the new connection and reuse the existing session.

4. **P3, `Telemetry/EcosystemTelemetry.swift:66` does not de-duplicate harnesses.** A hostile server can return up to 512 KiB of `agent:codex` lines. `probeBlocks` then emits one script block per entry and sends a huge command back to that server. Dedupe with a `Set`.

5. **P3, `Telemetry/TelemetryParser.swift:228-242` (`splitSections`) caps `@@DF` at 400 lines.** Overlay and shm mounts count toward the cap, so a Docker host with several hundred containers can lose later real mounts, such as `/data`. A full disk there would then show as online. Consider filtering ignored filesystems before the cap, or raising the cap for DF.

6. **P3, `Telemetry/TelemetryParser.swift:219-228` (`framedBody`) matches markers only after trimming `\r`.** If the Windows PowerShell output ever carries trailing spaces or a BOM on the marker lines, framing fails. Trimming whitespace in the comparison would make it robust. I saw no evidence that this happens today.

## Round 1 answer

**Verdict: FAIL.** One P1: a server's output can crash the app. The unreviewed claims are listed at the end.

1. **P1** `Telemetry/TelemetryParser.swift:316-318`, `Telemetry/MacOSMetricsAdapter.swift:372-374` and `Telemetry/TelemetryParser.swift:256-257` use unchecked `UInt64` arithmetic on server output. This is a remote crash of the whole app.
   - In `parseDF` and `parseMacDF`, `totalK * 1024`, `usedK * 1024` and `availK * 1024` trap on overflow. A DF line such as `x 18446744073709551615 1 1 1 /` is enough.
   - In `parseCPUTicks`, `user + nice + system + irq + softirq + steal` and `nonIdle + idle + iowait` trap the same way. A STAT line such as `cpu 18446744073709551615 18446744073709551615 1 1` does it.
   - `parseMemInfo` already uses the `*ReportingOverflow` calls, so this is an inconsistency, not a design choice.
   - Any monitored server can kill ClearView on every poll. This contradicts "Parsers treat server output as hostile".
   - Fix: use `multipliedReportingOverflow` and `&+` with a clamp, or skip the line. Add targeted tests for these two cases.

2. **P2** `Telemetry/EcosystemTelemetry.swift:696`, `:718` and `:618` do quadratic work on hostile output, and it runs on the `NodePoller` actor. `probe` is actor-isolated and calls `adapter.parse` synchronously.
   - Each `MCPITEM` line with no port calls `agentRawLines.contains { localizedCaseInsensitiveContains }`. A 512 KiB reply with about 12k such lines and 12k AGENTS lines makes roughly 1e8 locale-aware substring searches.
   - `parseAgents` is also O(sessions × procs) through `procs.first(where:)`.
   - One hostile server freezes polling and `removeHost` for every host, on every poll.
   - Fix: cap items per section (the script caps at 25; the parser does not), build a lowercased lookup once, and parse off the actor.

3. **P2** `Telemetry/TelemetryParser.swift:20-21`, `Telemetry/MetricsAdapter.swift:127-128` and the macOS adapter find `@@BEGIN` and `@@END` by substring search anywhere in the output, not as whole lines.
   - Any process name, container name or filename containing `@@END` cuts the output at that point.
   - `@@PS` comes before `@@SYS` and `@@DOCKER`. An unprivileged user running a process called `@@END` that reaches the top 10 by CPU hides failed units and unhealthy containers, and the host shows `online`.
   - Forged `@@SYS` lines can also add content to a section, because `splitSections` appends duplicates.
   - Fix: require `@@END` as a whole line (`^@@END$`) and use the last one; take only the first of each section.

4. **P2** `SSH/SSHConnectionPool.swift:298-305` has the catch block call `closeAndRemove(hostID:)` without checking whose session it is.
   - A poll running under an old stamp fails, for example `superseded` thrown at line 292 or 296, or the session was closed by `disconnect`.
   - Its catch block closes whatever session is now in `sessions[host.id]`. That can be the newer poll's fresh session.
   - The newer poll's command then fails and shows `offline`, with 5 s of backoff.
   - Fix: close only if `sessions[id]?.stamp == revision`.

5. **P2** `SSH/SSHConnectionPool.swift:321`, `:334` and `:389-392` unlock keys outside the deadline, and `Polling/NodePoller.swift:243` waits for the slowest host.
   - `signInOffer` runs before `runWithTimeout`, so the poll deadline does not cover it.
   - bcrypt can take minutes (up to 10,000 rounds), and `Task.detached` has no cancellation.
   - `Security/SignIn.swift:89` reads the key file with `String(contentsOfFile:)`: no size cap and no regular-file check, so a path that is a FIFO or `/dev/zero` hangs the poll.
   - `pollAll` returns only when every host task has finished, so one slow unlock stalls the UI update for all hosts. This happens after every network change, because `disconnectAll` clears `unlockedKeys`.
   - Fix: put key loading inside the deadline, and stream results per host.

6. **P2** The documented 64 KB truncation breaks MCP discovery, and a `xargs` quirk leaks home-folder names.
   - `Telemetry/EcosystemTelemetry.swift:293` calls `json.loads(fh.read(65536))`. `~/.claude.json` is usually larger than 64 KB, so `json.loads` throws, the bare `except: pass` swallows it, and the remote Claude Code MCP list is silently empty. The local reader reads the whole file, so the two disagree.
   - `Telemetry/EcosystemTelemetry.swift:221` runs `find … | xargs ls -t`. With no `rollout-*.jsonl` files, GNU xargs still runs `ls -t` in the current directory.
   - The loop then emits `SESS:codex` lines named after recently modified entries in the user's home folder. That is wrong data, and it leaks filenames to the UI when agents are on.
   - Fix: use `xargs -r`, or avoid the pipe. Read the MCP file in full, or fail visibly.

7. **P2** `Storage/ClearViewStorage.swift:283-285` and `:302` stop writing all history and the widget snapshot when one value is NaN or infinite.
   - `Telemetry/MetricsAdapter.swift:149-150` (Windows `CPU:`) and `MacOSMetricsAdapter.swift:261-275` (`top` "nan%") accept NaN or inf. The macOS `min(max(NaN,0),100)` stays NaN.
   - `JSONEncoder` throws on non-finite values and `try?` discards the error. History is never persisted for any host, and the widget snapshot never updates, until the bad sample leaves the 1,440-sample ring.
   - The same unvalidated `Double` reaches the UI from `load*`, temperature and process values.
   - Fix: add a `Double.finiteOrNil` guard in the parsers and encode with `.convertToString`.

8. **P2** `SSH/SSHConnectionPool.swift:267` never re-checks `known_hosts` for a pooled session, which contradicts the docs.
   - `docs/signin-privacy.md` says "`@revoked` … Nothing overrides this" and "`@revoked` entries always win" (SECURITY.md). Checks run only on fresh connections.
   - If the user adds a `@revoked` line after a compromise, the live session keeps running commands until a restart or a network change.
   - Fix: hash the `known_hosts` mtime into `configHash`, or cap session age.

9. **P2** `Telemetry/LocalMacMetricsCollector.swift:392`, `:461` and `:582` do blocking, unbounded work on the cooperative pool.
   - `collect` runs inside `group.addTask`, so `DispatchSemaphore.wait(2.5)` and a synchronous `Process` block a Swift-concurrency thread each poll, including 2 s Live mode.
   - `scanFiles` recursively enumerates `~/.codex/sessions` and similar folders every poll.
   - `~/.claude.json` is read, split and JSON-parsed in full every poll, and it can be tens of MB.
   - Fix: cache by mtime, move the work to a dedicated queue, and cap file sizes.

10. **P2** Several tests do not test what their names say.
    - `Tests/ClearViewCoreTests/HostileOutputTests.swift:50` is documented as feeding "every parser". It never fuzzes the Windows adapter, `SSHConfigImporter`, `KnownHostsFile` or `OpenSSHKeyFile`, and it cannot produce a six-column DF line or a STAT line with the huge values from finding 1. Its `try?` hides failures.
    - `SignInPrivacyTests.swift:405` ("setting read when each command is built") is vacuous. The hook also bumps the fence, so the poll stops through `superseded` and `results == nil` is true even if the switch were ignored.
    - `SignInPrivacyTests.swift:344` only tests a dictionary. "Kept only after it unlocked" and "a wrong one is forgotten" are not covered.
    - `SignInPrivacyTests.swift:374` feeds `MCPITEM` column 4 data that the real script never emits. The Python script's privacy claim is untested.

11. **P3** Minor items.
    - `Security/SignIn.swift:373-385`, `:416-428`: if `readOwnFile` or parsing fails after `writeExclusive`, the `.new` staging file holding a plaintext private key is left behind.
    - `Security/SignIn.swift:160` and `:105`: a key with more than 10,000 rounds is reported as "not an OpenSSH private key". A corrupted plain key says "wrong passphrase".
    - `SSH/SSHConnectionPool.swift:84-86`: `revisions` grows for every throwaway test ID and deleted host and is never pruned. The `Task.sleep` timer at line 498 outlives a successful command until the timeout.
    - `SSH/SSHConnectionPool.swift:367`: authentication failure is detected by matching the text "allAuthenticationOptionsFailed".
    - `Polling/NodePoller.swift:306-337`: `NetworkPathWatcher` mutates `debounceWork` and `lastSignature` from `stop()` and from the handler without a lock.
    - `Telemetry/TelemetryCommand.swift:76`: the `|| ps …` fallback never runs, because the pipeline exit status is `head`'s.
    - `Telemetry/MetricsAdapter.swift:52-63`: an unknown OS, or an empty detect result, defaults to Linux and is cached. Windows with PowerShell as its default shell breaks on `||` and on `$` expansion in the probe.
    - `Telemetry/MacOSMetricsAdapter.swift:42-44`: `DOCKER:DENIED` is also printed when the Docker daemon is simply stopped.
    - `Telemetry/EcosystemTelemetry.swift:696`: a short MCP name such as `a` matches almost any agent line and shows as running. A port outside 3000-9999, or beyond the first 12 ports, shows as not running.
    - `Models/Models.swift:179`: `hosts.json` is decoded without validating `port` (0, negative or over 65535) or an empty hostname. I did not verify whether NIO traps or throws on a bad port.
    - Docs drift: `Package.swift` declares iOS 17, but the target uses `Process`, IOKit and `renamex_np`. `import CCitadelBcrypt` relies on a transitive module. The `LocalMacMetricsCollector` header says "zero subprocesses" but it runs `/bin/sh`. The PORTMAP `docker ps` command is missing from SECURITY.md.

**Over-built or missing:**
- Over-built: the dead `MCPFILE:` JSON path in `parseMCPs`.
- Missing: any size or count caps in the parsers; line-anchored framing; non-finite value validation; a session-age or `known_hosts` recheck for pooled sessions.

I found no user-supplied string reaching a shell command. I also found no passphrase written or logged. The host-key handshake logic matches the docs.
