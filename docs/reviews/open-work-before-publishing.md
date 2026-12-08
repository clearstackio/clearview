# Review: open-work-before-publishing

- Reviewer: Claude (Claude Code review subagents, agent-skills:code-reviewer, read-only, told not to read
  ~/.ssh, ~/Library, build/ or anything outside the repository, and not to launch the app). The owner asked for a
  self-review ("Self review").
- One review covered two commits: (a) core (`Packages/ClearViewCore`), (b) app (`App/`, with docs).
- Round 1 reviewed `git diff 045ce0a` plus the uncommitted work: the whole branch since the home page,
  including the three commits reviewed by Codex in [app-first-release.md](app-first-release.md). Round 2 reviewed
  the uncommitted fixes against `8d6f15c`.
- The change: the open findings left by the Codex review (a connection test running on after Cancel, overlapping
  Unlock attempts in the passphrase sheet), the owner's open question on the AI-agent opt-in after an address
  change (decided: a new destination switches it off in the sheet), and one running copy of the app
  (`SingleInstanceLock`), formerly open work 6 before a binary release.

## Rounds

| Round | Verdict | Blocking findings (P1/P2) |
| --- | --- | --- |
| 1 | PASS WITH CHANGES | 2 P2 |
| 2 | PASS WITH CHANGES | 0 |

## Outcome

Round 1's two P2s are fixed. Sparkle now starts only after the lock is taken, so a second copy quits before it
reads or writes anything. The lock now tells "another copy holds it" apart from "cannot make the lock file", and
in the second case the app runs and says so. Of round 1's P3s, these are fixed:

- 3: the test stamp is read before the await.
- 4: a restarted loop polls once the chain is empty.
- 5: canTest uses trimmed names.
- 6: the selection is recomputed after a delete.
- The unsure note: the passphrase sheet's dismissal no longer declines the next key.

Two P3s are recorded in `docs/decisions.md`: 7, the agent reset is UI only, and 8, the poll chain has no tests.
P3 9 needs no change: `example.ts.net` and `web-01.defined.net` are in overlay classifier tests, which must use
the real suffixes, as `100.64.x` must use the real range.

Of round 2's P3s, these are fixed:

- 1: the stamp is read in `runTest()` itself.
- 2: an interrupted test says "The test was interrupted. Test again." instead of "Settings changed".
- 3: a second copy that finds no running copy to bring forward explains that one is running, instead of
  quitting silently.

Not done: 4, forgetting a test's fence entry. A forgotten entry restarts at revision 0, so a stale stamp could
match again; the entries cost a few bytes each. Item 5 is already open work.

## Round 2 answer

Round 1's four items are in and I found no P1 or P2 bugs in them. `swift test` passes (74 tests). I did not build
the app target, and the poll chain in `HostMonitorStore` has no tests. The docs match the code.

**Checked and correct**

- **Poll chain counters:** `pollsPending` is decremented only in `pollFinished()`, and both the poll job and the
  network-reset job go through it. The poll that `pollFinished()` re-enqueues from inside a chain job waits on the
  finishing task, which ends right after, so there is no self-wait. I walked the timer, Refresh, network change,
  add/edit and delete cases and found no lost or doubled polls.
- **`pollWanted` with refresh off:** it cannot cause probes. A stale flag leads to an `enqueuePoll(force: false)`
  that `runPoll` stops at its `cadence != nil` guard. With refresh off no loop exists, so the flag is not set
  again.
- **Lock lifetime and exit path:** the fd is `O_CLOEXEC`, so child processes do not inherit it. The store owns the
  lock for the app's lifetime, and the kernel releases it on exit or crash. `exit(0)` happens before Sparkle
  starts and before any store file is read or written. The `unavailable` message reaches the window banner, though
  a later successful save clears it.
- **Sheets:** `set: { _ in }` is safe because both exits clear `pendingUnlock` in the store (`declineUnlock` and
  `unlock`). `isUnlocking` disables every control and `interactiveDismissDisabled` blocks Esc. `fill()` on appear
  does not trigger the agent reset, since the destination goes from "not same" to "same". The reset triggers on a
  real destination change and is not undone by reverting the address. After delete, the selection never keeps a
  deleted server or an empty group.

**P3 (later)**

1. `App/State/HostMonitorStore.swift:308-311` and `App/Views/AddEditNodeSheet.swift:553`: the fence stamp is read
   when the sheet's `Task` starts, not in `runTest()`. If a connection field changes between `runTest()` returning
   and the `Task` running, `cancelTest` bumps first, the stamp is already new, and the probe goes to the old
   draft's address. Only the result is discarded. Fix: read `fences.current(testID)` synchronously in `runTest()`
   and pass it into the `Task`. The `testConnection` comment overstates the guarantee.
2. `Packages/ClearViewCore/Sources/ClearViewCore/Polling/NodePoller.swift:110-120`: the test is now stamped with
   the epoch, so a network change (`bumpAll`) during a test ends it with `superseded`. The sheet then shows
   "Settings changed while connecting", which is misleading when nothing was edited. Fix: map `superseded` on a
   test to "Network changed. Test again", or retry the test once.
3. `App/ClearViewApp.swift:27-28`: if the lock is held but no other process with this bundle ID is found (for
   example a different build or a stuck process), the second copy exits silently. If the running copy has no
   window, `activate()` brings nothing forward. Fix: show an alert before `exit(0)` when no running copy is found,
   or ask the running copy to open its window.
4. `Packages/ClearViewCore/Sources/ClearViewCore/SSH/SSHConnectionPool.swift:75-87`: every cancelled test leaves a
   UUID entry in `ConnectionFences.revisions`. It is negligible, but a `forget(testID)` after the test would remove
   it.
5. `docs/decisions.md`: the new open item says the poll chain has no tests. Moving it into ClearViewCore as a plain
   type would let the Refresh, network-change and `pollWanted` scenarios above be tested directly.

**PASS WITH CHANGES.** The changes are optional and none block publishing.

## Round 1 answer

**Verdict: PASS WITH CHANGES.** I found no P1. The 73 ClearViewCore tests pass (`swift test` with the scratch path
you gave). I did not build or launch the app. Nothing was edited.

**Checked and found sound**

- The poll chain in `HostMonitorStore.swift` is consistent. I traced `pollsPending`, `refreshPending`,
  `resetQueued` and `resetRetries` through timer, Refresh, network-change, delete and edit sequences and found no
  leak or deadlock.
- History is applied with no suspension between the check and the write, and stale or deleted hosts are skipped.
- Server-number traps: I found none left in `App/` or `WidgetExtension/`.
  - The `Int(` sites are safe: local values, 0–100 digit keys, and a ratio clamped before rounding.
  - The `reduce` calls sum only counts or go through `SafeNumbers`.
  - The widget's JSON uses `TolerantJSON`, so a NaN percentage cannot stop the snapshot from being written.
- The core changes (port validation, `jumpPinBaseline`, `sameDestination`, `keyFilePaths`, `reader`) match their
  tests, and those tests assert real behaviour. The lock test uses two file descriptors in one process, which
  `flock` treats as separate holders, so it is a valid check.

**P2**

1. `App/ClearViewApp.swift:10`: `SPUStandardUpdaterController(startingUpdater: true …)` is a stored-property
   initializer, so it runs before the `init()` body that takes the lock. A second copy therefore starts Sparkle,
   which can touch defaults or a first-run prompt, and then calls `exit(0)`. That contradicts the decision "quits
   before reading or writing anything" in `docs/decisions.md`. Fix: create the controller inside `init()` after
   the lock succeeds, or make it lazy.
2. `App/ClearViewApp.swift:15-21` and `SingleInstanceLock.swift:acquire`: `acquire` returns nil both when another
   copy holds the lock and when `open` fails, for example a private folder that cannot be written. In the second
   case the app exits silently with no other copy to bring forward, so it looks like a crash on launch. Fix:
   return a result that tells the two apart. On open failure, show an alert or run without the lock and show the
   banner.

**P3**

3. `NodePoller.swift:117` (`fences.current(testID)`, read inside the actor): the test's stamp is read after the hop
   into the actor. If the sheet closes or the draft changes between `runTest()` and that point, `cancelTest` has
   already bumped the fence and the stamp read picks up the new value, so the abandoned test runs fully. The
   result is discarded, but probes still go out, which breaks the "abandoned test sends nothing more" claim in
   `docs/signin-privacy.md`. The window is small. Fix: read `fences.current(testID)` in
   `HostMonitorStore.testConnection` on the main actor and pass the stamp in. `abandonedTestStops` does not cover
   this case. Test fence entries are also never removed from `ConnectionFences.revisions`, which only costs a
   little memory.
4. `HostMonitorStore.swift:425` and `:422`: `restartPollingLoop()` calls `enqueuePoll(force: false)`, which is
   dropped while any poll is queued or running. A host just added or edited (its snapshot is cleared on edit) can
   then show nothing until the next tick, up to 60 s. Fix: remember that a poll is wanted and run one when the
   chain empties.
5. `AddEditNodeSheet.swift:384` and `:513-514`: the server address and user are trimmed in `buildConfig`, but the
   jump host name and user are not. `sameAddressAsOriginal` also compares the untrimmed address, so a duplicate
   with a trailing space gets past the "Change the address" gate. `canTest` accepts a jump host of only spaces.
   Fix: trim these in one place.
6. `HostMonitorStore.swift:deleteHost`: `selection` can keep a deleted ID in `.nodes(ids)` (multi-select) or be
   left on a group that is now empty. The title then says "N Nodes Selected" with the wrong N. Fix: recompute
   `selection` after the delete.
7. Agent opt-in reset is UI-only. It lives in the sheet's `onChange`. `HostConfigStore.applying` accepts an edit
   that changes address, port, user or jump host while still carrying `collectAgents = true`. Today only the
   sheet and `setAgents` call `save`, so it is not reachable. AGENTS.md says rules belong in ClearViewCore.
   Because the person may re-enable the switch before saving, the core cannot tell that apart without more state,
   so I am not proposing a specific fix.
8. The poll-chain state machine has no tests. It lives in `App/` and has five counters and flags. Extracting it
   into ClearViewCore as a pure type would allow tests for the cases listed in the decisions doc: Refresh during a
   poll, network change during a poll, and refresh off.
9. `JumpHostTests.swift:143` and `:145`, and `ClearViewCoreTests.swift:272`: `example.ts.net` is not reserved, and
   `.ts.net` is Tailscale's real domain. The rule asks for `example.net`.

**Unsure**

- `ClearViewApp.swift:33-36`: the passphrase sheet's binding setter calls `declineUnlock()` on every dismissal. If
  SwiftUI delays that call until after `unlock()` has queued the next key's prompt, it could mark the next key as
  declined. I could not confirm the ordering without running it.

**Docs:** the only contradiction is the "before reading or writing anything" claim, which P2 item 1 breaks.
