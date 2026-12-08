# Review: app-first-release

- Reviewer: Codex (`codex exec --sandbox read-only`, Codex home `~/.codex.CS`), read-only, told not to read
  ~/.ssh, ~/Library, build/ or anything outside the repository. `~/.codex` was at its usage limit.
- One review covered three commits: (a) core, the ClearViewCore changes the fixes needed; (b) app, the macOS app
  (`App/`, `assets/`) committed for the first time, with docs; (c) widget (`WidgetExtension/`). Each round reviewed
  the whole change against the last commit before it, `bd03a38` (the tree of `045ce0a`).
- Round 1 reviewed the working tree; rounds 2 to 8 each reviewed one tree, listed below.

## Rounds

| Round | Tree | Verdict | Blocking findings (P1/P2) |
| --- | --- | --- | --- |
| 1 | working tree | FAIL | 3 P1, 5 P2 |
| 2 | 3df5e64 | FAIL | 1 P1, 3 P2 |
| 3 | 888f44d | FAIL | 3 P2 |
| 4 | 5845078 | FAIL | 2 P2 |
| 5 | 93c18cd | FAIL | 2 P2 |
| 6 | 58ace43 | FAIL | 1 P2 |
| 7 | 47bdca8 | FAIL | 2 P2 |
| 8 | 430c11b | FAIL | 1 P2 |

## Outcome

Every P1 is fixed or was already listed as a blocker for a binary release. Round 1's crash (numbers from a server
converted or summed without a check) is fixed in ClearViewCore (`SafeNumbers`), with tests. So is round 2's
far-future agent session time. Round 1's P1s on two running copies and the Blowfish licence were already open
work 6 and 2 in `docs/decisions.md`; they block a binary release, not publishing the source.

Each fix round was confirmed by the next. From round 3 on, each round's P2s were narrower races in the fixes
themselves (refresh queueing, network resets, unlock retries) or new areas. Rounds 2 to 7's P2s are fixed. Three
findings are deferred and listed under Product gaps in `docs/decisions.md`:

- Round 7 P2, a connection test that keeps running after Cancel: it probes only the address the person pressed
  Connect for, and its result is discarded. The fix needs a fence for each draft test.
- Round 8 P2, an edit to a new address keeping the AI-agent opt-in: a product decision for the owner (the switch
  is shown, on, in the sheet that saves). Recorded as "Decide".
- Round 8 P3, overlapping attempts in the saved-key passphrase sheet.

Not rerun after round 8: nothing changed in code after it; only `docs/decisions.md` gained the deferred items.

## Round 8 answer

**FAIL**

- **P2 — Editing a server carries its agent telemetry consent to a different server.** Change the address of a server with agent collection enabled, then connect and save. The next poll collects agent and MCP details from the replacement without a fresh opt-in. Bind consent to the destination and reset it when the server address, port, or jump route changes. `App/Views/AddEditNodeSheet.swift:421` · `App/Views/AddEditNodeSheet.swift:482`
- **P3 — The saved-key Unlock sheet still accepts overlapping attempts.** Press Unlock, then Not now while bcrypt runs. The earlier attempt can still cache the passphrase and clear the next prompt. Disable repeat submission and discard completions after dismissal. `App/ClearViewApp.swift:101` · `App/State/HostMonitorStore.swift:477`

Static review confirms that Refresh Off is loaded before startup polling and that the draft’s passphrase field and Unlock button are disabled during bcrypt. The abandoned connection test remains deferred as documented. Tests and build were not rerun in this read-only review.

## Round 7 answer

**FAIL**

- **P2 — `App/Views/AddEditNodeSheet.swift:514`, `Packages/ClearViewCore/Sources/ClearViewCore/Polling/NodePoller.swift:115`.** Cancel during a slow connection test and the abandoned draft can still authenticate and send probes. The revision check runs after the test returns, and the test passes no fixed fence stamp. Give each draft test a fence stamp and invalidate it when connection fields change or the sheet closes.
- **P2 — `App/State/HostMonitorStore.swift:28`.** Set Refresh to Off, then quit and reopen ClearView. The app resets to 15 seconds and immediately probes saved servers without a manual Refresh. Persist the selected interval and restore it before starting the polling loop.
- **P3 — `App/Views/AddEditNodeSheet.swift:258`.** With the connection fields unchanged, an Unlock can still clear a replacement passphrase typed while bcrypt runs. Disable the field and Unlock button while the attempt is pending.

The direct field comparison closes Round 6’s wrong-address retry race. Settings now counts jump-only key use and counts each server once per key. This was a static, read-only review.

## Round 6 answer

**FAIL**

- **P2** — The stale Unlock retry is still reachable. An address edit updates the text binding immediately, but `testRevision` changes in SwiftUI’s later `.onChange` callback. If Unlock completes between those steps, the revision still matches and `runTest()` reads the new address. Invalidate the revision synchronously when connection fields change or Cancel is pressed, and retry using the draft captured when Unlock was pressed. `App/Views/AddEditNodeSheet.swift:109` · `App/Views/AddEditNodeSheet.swift:262`
- **P3** — A stale successful Unlock can clear a passphrase entered for the newer draft. Move the field clear inside the revision guard. `App/Views/AddEditNodeSheet.swift:261`
- **P3** — Settings lists jump-only keys but counts only destination sign-ins, so a key in use can show “0 servers.” Count hosts using `keyFilePaths`. `App/Views/SettingsView.swift:66`

The two-network-change case coalesces to one reset and one retry with refresh Off. I found no other P1 or P2 source-publishing blockers in the read-only review.

## Round 5 answer

**FAIL**

- **P2** `App/State/HostMonitorStore.swift:289` — With refresh Off, two network notifications during one slow manual Refresh each queue a retry. The resets are serialized, but the second reset still triggers another full probe after the first retry succeeds. Coalesce retries for the same interrupted poll and run one retry after the latest pending reset.
- **P2** `App/Views/AddEditNodeSheet.swift:252` — If the user changes the address while a key unlock is running, unlock completion calls `runTest()` on the new address without a new Connect action. Capture the draft revision before unlocking and retry only if that draft is still current and the sheet is open.

The saved server-pin baseline now matches the connection test and retry when moving away and back. The review was read-only. I did not rerun the tests or build.

## Round 4 answer

**FAIL**

- **P2 · Network changes can run a queued Refresh twice while Off.** A Refresh waiting when the network changes can start and send probes while the reset is still closing old sessions. When the reset returns, the handler uses its earlier `refreshPending` value to queue a second forced poll. Put the reset on the same serial chain and let the waiting Refresh run once after it. Enqueue a retry only for a poll the reset invalidated. `App/State/HostMonitorStore.swift:289`
- **P2 · The server pin used by Connect can differ from the one Save checks.** Move a server from A to B using `known_hosts` for B, which leaves A’s pin stored. Move it back after A rotates its key. Connect tests against A’s old pin and succeeds after confirmation, but Save expects an empty replacement baseline and rejects the edit. Use the stored pin’s endpoint to derive a shared server baseline for testing, confirmation retries, and saving. `Packages/ClearViewCore/Sources/ClearViewCore/Storage/ClearViewStorage.swift:174` · `App/Views/AddEditNodeSheet.swift:512`

The jump-pin fix, queued-timer guard, unlock behavior while Off, timer ownership, and fixture address changes check out by inspection. I relied on your reported test and build results.

## Round 3 answer

**FAIL**

- **P1** No findings. The parser drops non-finite and far-future session times, and the view uses a checked integer conversion.
- **P2** The sheet can test with a jump pin that save discards. If a source moved from jump A to jump B and retained A’s inactive pin, a duplicate switched back to A can connect using that pin, save successfully, and fail its first poll because the copy has no pin. Derive one endpoint-filtered baseline from the stored record for testing, confirmation, and commit. Keep the source compare-and-set and continue discarding pins supplied by drafts. `App/Views/AddEditNodeSheet.swift:479`, `Packages/ClearViewCore/Sources/ClearViewCore/Storage/ClearViewStorage.swift:182`
- **P2** A network change can trigger a probe while refresh is Off. If a timer poll is queued when Off takes effect, `pollsPending > 0` counts it as interrupted even though it exits without probing. The network handler then queues a forced poll. Track the running poll separately from queued work and retry only a poll the reset actually interrupted. `App/State/HostMonitorStore.swift:287`
- **P2** Unlocking a key forces a fleet poll while refresh is Off. A passphrase prompt opened by an earlier timer poll can stay up after the cadence changes. Gate the post-unlock poll on cadence or an outstanding manual refresh. `App/State/HostMonitorStore.swift:452`
- **P3** The timer keeps waking after its store is released because the weak reference only skips the enqueue. Exit the loop when `self` is gone. `App/State/HostMonitorStore.swift:299`
- **P3** The jump-host fixtures still use `10.0.4.12`, contrary to the repository’s documentation-address rule. Replace it and the matching assertions with an RFC 5737 address before publishing. `Packages/ClearViewCore/Tests/ClearViewCoreTests/JumpHostTests.swift:33`

The poll chain serializes batches and coalesces waiting Refresh requests. The widget now distinguishes an empty snapshot from an unavailable App Group. Review was read-only against the supplied trees. The external round 2 file was outside the permitted scope, and the reported tests and build were not rerun.

## Round 2 answer

**FAIL**

### P1

- **Remote telemetry can still crash the app.** With agent collection enabled, a far-future session timestamp passes the parser’s age filter. Rendering the session then converts the interval to `Int` before clamping it. Reject invalid timestamps in Core and use a checked conversion in the view. `Packages/ClearViewCore/Sources/ClearViewCore/Telemetry/EcosystemTelemetry.swift:590` · `App/Views/NodeDetailView.swift:1277`

### P2

- **Refresh Off still has automatic entry points.** Selecting Off in Settings while Live is active keeps two-second polling. A timer task cancelled before it starts can also enter its first poll. Make refresh mode a single setting and recheck cancellation and mode before starting automatic work. `App/Views/SettingsView.swift:35` · `App/State/HostMonitorStore.swift:261`
- **A queued Refresh can still be lost.** The store clears the queue before scheduling the forced poll. A timer can claim the hosts in that gap, and the poller skips hosts already in flight. A network reset can also invalidate a manual poll before it runs. Reserve the forced poll synchronously and serialize its start with automatic polls and connection resets. `App/State/HostMonitorStore.swift:246` · `App/State/HostMonitorStore.swift:294` · `Packages/ClearViewCore/Sources/ClearViewCore/Polling/NodePoller.swift:203`
- **Duplicate tests and saves can use different jump pins.** The sheet tests against the captured source pin, while saving uses the current stored pin. If the jump key changes again during confirmation, the sheet also drops the duplicate’s original fingerprint from `replacing`, so Save rejects a successful retest. Use the same stored, endpoint-matched baseline for testing and committing, and require a retest if it changes. `App/Views/AddEditNodeSheet.swift:479` · `App/Views/AddEditNodeSheet.swift:510` · `Packages/ClearViewCore/Sources/ClearViewCore/Storage/ClearViewStorage.swift:175`

### P3

- **The small widget misdiagnoses missing data.** A signed build with no snapshot yet tells users they need a signed build. Use “Open ClearView” for missing data and reserve the signing explanation for a known signing state. `WidgetExtension/ClearViewWidget.swift:69`

Static review confirmed the byte-sum and percentage guards, jump-only key discovery, history application guards, form and commit port validation, and read-only widget store. The two-copy data loss and Blowfish licensing items remain documented binary-release blockers. `git diff --check` passed. Builds and tests were skipped under the read-only constraint. `docs/decisions.md:101`

## Round 1 answer

**FAIL**

### P1 — Must fix before publishing

- **Malformed telemetry can crash the app.** Out-of-range uptime and disk percentages can trap during `Int` conversion, and individually valid RAM counters can overflow when summed across hosts. Validate metric ranges and use checked arithmetic in ClearViewCore. Render invalid values as unavailable. `App/Theme/ClearViewTheme.swift:178`, `App/Views/NodeDetailView.swift:761`, `App/Views/GroupOverviewView.swift:267`
- **A second app instance can undo a saved privacy change.** Each instance loads its own host list and later rewrites the whole file. An instance with a stale list can keep collecting agent details after the other instance opts out, then restore the opt-in on its next save. Enforce a single running writer and poller before loading hosts. The decisions already flag this release blocker. `App/State/HostMonitorStore.swift:117`, `App/State/HostMonitorStore.swift:334`, `docs/decisions.md:115`
- **About advertises redistribution while the bundled Blowfish licence is unresolved.** The displayed app licence and pinned package versions match the repository. Resolve the documented advertising-clause issue before shipping the binary, then align About and the bundled notices with the resolution. `App/Views/SettingsView.swift:167`, `docs/decisions.md:103`

### P2 — Should fix before publishing

- **Jump-host sign-in breaks in two common paths.** After relaunch, the unlock queue omits keys used solely by jump hosts. Duplicate also drops the original jump pin, prompting users to reconfirm an unchanged bastion. Enumerate both hops’ effective keys in Core and carry the saved jump pin through duplication only for the same endpoint. `App/State/HostMonitorStore.swift:397`, `App/Views/AddEditNodeSheet.swift:467`
- **Refresh Off still sends probes.** Restarting the loop polls before checking for a cadence, and network changes force a poll regardless. Gate automatic triggers before starting work. Also queue an explicit Refresh behind a same-host poll already in flight, since Core can currently skip it. `App/State/HostMonitorStore.swift:239`, `App/State/HostMonitorStore.swift:249`
- **History can be applied after a delete or a newer poll.** The store checks the fence and poll order before awaiting history, then assigns history after resuming. Fetch history first and recheck current membership, fence and poll order immediately before applying both values. Apply the same membership check to startup history loading. `App/State/HostMonitorStore.swift:129`, `App/State/HostMonitorStore.swift:292`
- **An invalid port silently connects on port 22.** Duplicate can also accept the original endpoint because its comparison uses a different port conversion. Validate one normalized draft in Core and use it for comparison, testing and saving. `App/Views/AddEditNodeSheet.swift:343`, `App/Views/AddEditNodeSheet.swift:451`
- **The widget’s reader can write to the App Group.** Constructing the default snapshot store creates the directory and sets its permissions. Give the widget a read-only store and leave directory creation to the app. The small widget should also show “Open ClearView” when no snapshot exists. It currently shows a green `0/0`. `WidgetExtension/ClearViewWidget.swift:22`, `WidgetExtension/ClearViewWidget.swift:74`, `Packages/ClearViewCore/Sources/ClearViewCore/Storage/ClearViewStorage.swift:23`

### P3 — Later

- **Several labels overstate what the app knows.** SSH timing measures probe duration, so label it “probe time.” A file-backed key is readable by other unsandboxed apps running as the same macOS user, so replace “only ClearView can read” with the actual access scope. `App/Views/NodeDetailView.swift:662`, `App/Views/SettingsView.swift:89`

Both files in `assets/` are PNG images. All four plists and entitlements passed lint. The source configuration matches the Hardened Runtime, sandbox, App Group and Sparkle decisions. The widget payload uses the documented fields. I found no app-side Keychain calls, embedded private keys or private hosts, or remote commands assembled from host names, user text or server output. This was a read-only source review. Build, signing and installed-widget behavior remain unverified.
