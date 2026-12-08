# Review: launch-media

- Reviewer: Codex (`codex exec --sandbox read-only`, `CODEX_HOME=~/.codex.CS`), told not to read ~/.ssh, ~/Library,
  build/ or anything outside the repository, and not to launch the app.
- The change: a Debug-only demo mode (`DemoMode`) for README screenshots and the launch video, an offline mode
  for stores that do not poll (previews and the demo), a bundle id setting (`CLEARVIEW_BUNDLE_ID`) so the
  demo build is its own app, `scripts/launch-media/` (screenshots, frames, video), and the README screenshots.
- Rounds 5 and 6 were told the severity rule: P1/P2 only for a path that harms the person's real data, servers,
  settings or clipboard, because the demo build exists only in build/ on the developer's Mac.

## Rounds

| Round | Verdict | Blocking findings (P1/P2) |
| --- | --- | --- |
| 1 | FAIL | 1 P1, 3 P2 |
| 2 | FAIL | 2 P1, 1 P2 |
| 3 | FAIL | 1 P2 |
| 4 | FAIL | 2 P2 |
| 5 | FAIL | 1 P2 |
| 6 | FAIL | 1 P2 (two paths): one fixed, one declined |

## Outcome

Fixed:

- A store that does not poll (`isOffline`) never connects (`OfflineTransport` fails before any key or known_hosts
  is read), keeps its files and ClearView key in a temporary folder, writes no widget snapshot and requests no
  widget reload, and does not poll, check or unlock key files, run `ssh -G`, list or browse `~/.ssh`, or write
  the clipboard. This also protects SwiftUI previews.
- Demo mode exists only in the build whose bundle id is `io.clearstack.clearview.demo`, which always shows a
  scene. It has no menu bar item and no Settings, ignores clicks from its first frame and drops every key event
  from launch. Its keep-in-front timer ends with its window.
- `make.sh` builds into `build/launch/DerivedData` with that bundle id, starts and stops only its own processes,
  waits for each window with a timeout and names the scene that failed.
- The alt texts and the video's Docker card say only what the images show. The video is 29 seconds long.

Declined (round 6): with the edit sheet opened through accessibility, selecting text in a field and choosing
Edit → Copy writes the clipboard. That is a person copying on purpose, which is what Copy is for. Round 6's
other path (the SSH target copy in node detail) now goes through the store's guard. It was fixed after round 6
and not reviewed again.

## Round 6 answer

**FAIL** — The Round 5 key-creation fix works. Both automatic copying and the “Copy public key” button reach the `isOffline` guard before accessing the clipboard. [HostMonitorStore.swift:576](../../App/State/HostMonitorStore.swift#L576)

- **P2 — The demo can still overwrite the real clipboard.** Open the edit sheet through Accessibility, select text in a field, and choose **Edit → Copy**. The native Copy command bypasses the store guard. The node detail’s SSH target tap handler also writes directly to `NSPasteboard.general`. Fix this by omitting editable sheets and native copy commands in demo mode, and routing the SSH target action through `store.copyToPasteboard`. [ClearViewApp.swift:77](../../App/ClearViewApp.swift#L77) · [NodeDetailView.swift:197](../../App/Views/NodeDetailView.swift#L197)

Reviewed `1d0a2b33` statically. The app was not launched.

## Round 5 answer

**FAIL.** Both Round 4 fixes check out. The demo’s Settings scene never creates `SettingsView`, and offline Add Node hides **Other…** and returns before creating the file picker. [ClearViewApp.swift](../../App/ClearViewApp.swift#L108) · [AddEditNodeSheet.swift](../../App/Views/AddEditNodeSheet.swift#L199) · [AddEditNodeSheet.swift](../../App/Views/AddEditNodeSheet.swift#L484)

- **P2 — Creating a demo key overwrites the real clipboard.** An accessibility action can activate **Create ClearView key** in Add Node. The key file goes to the temp directory, but creation automatically clears the shared pasteboard and copies the demo public key. This can erase text the developer just cut in another app. Guard `copyToPasteboard` when `isOffline` and hide the demo’s **Copy public key** button. [AddEditNodeSheet.swift](../../App/Views/AddEditNodeSheet.swift#L216) · [HostMonitorStore.swift](../../App/State/HostMonitorStore.swift#L566)

Static review only. `git diff --check` and `bash -n` passed. The app was never launched.

## Round 4 answer

**FAIL**

- **P2 — Settings bypasses the demo’s input lock.** Clicking **ClearView → Settings** opens a separate, interactive window after the main window’s mouse guard runs. **Open at login** can register the demo as a persistent login item. Omit the Settings scene in demo mode. [ClearViewApp.swift:107](../../App/ClearViewApp.swift#L107) · [SettingsView.swift:45](../../App/Views/SettingsView.swift#L45)
- **P2 — The manual SSH key browser still opens `~/.ssh`.** VoiceOver can activate **Add Node → Other…** through accessibility actions, bypassing the keyboard monitor and mouse guard. The resulting open panel starts in `~/.ssh` and shows hidden files. Hide **Other…** and guard `chooseKeyFile()` when `store.isOffline`. [SidebarView.swift:405](../../App/Views/SidebarView.swift#L405) · [AddEditNodeSheet.swift:484](../../App/Views/AddEditNodeSheet.swift#L484)

Static review confirms the Round 3 fixes for startup keyboard input, automatic key enumeration, and shortcut badges. The app was not launched.

## Round 3 answer

**FAIL**

- **P2 — Add Node still reads real SSH key filenames.** `App/State/DemoMode.swift:61` leaves a 300 ms window before input is blocked. Cmd-N during that window opens the sheet, and `App/Views/AddEditNodeSheet.swift:436` enumerates `~/.ssh` despite the importer guard. The key picker does the same at `App/Views/AddEditNodeSheet.swift:425`. Block node sheets for offline stores and guard key discovery and browsing directly.
- **P3 — Holding Command changes the capture.** `App/State/DemoMode.swift:74` drops key-down and key-up events, but `App/Views/SidebarView.swift:330` still handles modifier changes and displays shortcut badges. Skip the sidebar’s keyboard monitors in demo mode.

The bundle-ID gate, default fleet scene, and store guards close the round 2 startup, polling, passphrase, and `ssh -G` paths. Verified by static review only.

## Round 2 answer

**FAIL**

- **P1 — Demo keyboard shortcuts still reach real SSH files.** In the fleet scene, ⌘R checks the fixture’s `~/.ssh/id_ed25519` for a passphrase before `OfflineTransport` is called. ⌘N opens Add Node, which imports the real SSH config and can run its `Match exec` hooks. Guard polling, key access, and SSH config import at the offline boundary, and disable those shortcuts in demo mode. [HostMonitorStore.swift:379](../../App/State/HostMonitorStore.swift#L379) · [AddEditNodeSheet.swift:114](../../App/Views/AddEditNodeSheet.swift#L114)
- **P1 — The capture bundle can start live monitoring.** Opening the generated `.app` from Finder without a scene argument falls through to the normal startup path, where it takes the real lock, loads real hosts, and can poll them. Make the `.demo` bundle default to an offline scene or exit before normal initialization. [ClearViewApp.swift:16](../../App/ClearViewApp.swift#L16)
- **P2 — The documented manual launch can change installed preferences.** The example accepts an ordinary Debug bundle. Its Settings window remains reachable through ⌘, and writes appearance and refresh changes to the installed app’s defaults domain. Require the demo bundle ID for demo mode and update the example to point to that bundle. [DemoMode.swift:11](../../App/State/DemoMode.swift#L11) · [ClearViewApp.swift:107](../../App/ClearViewApp.swift#L107)

The source preserves the standard bundle IDs and menu bar item for Release and ordinary Debug launches. I checked the preview wiring, committed screenshots, and shell syntax. Preview rendering and launch behavior remain unverified at runtime.

## Round 1 answer

**FAIL.** Demo code is guarded by `#if DEBUG`, and the demo launch skips `hosts.json` and the instance lock. The demo still reaches real credentials and shared settings. The README table is valid GitHub-flavored Markdown, and all five image paths resolve.

- **P1 — Demo can read and replace real SSH credentials.** Refresh and Live can enter the real poller, read `~/.ssh/id_ed25519` and `known_hosts`, and attempt SSH. Add Node can enumerate real keys, and Settings → Sign-in can replace the installed copy’s ClearView key. Use a fixture-only store with no SSH or real key-store access, and remove the demo’s editing and sign-in controls. [HostMonitorStore.swift:100](../../App/State/HostMonitorStore.swift#L100), [AddEditNodeSheet.swift:432](../../App/Views/AddEditNodeSheet.swift#L432), [SettingsView.swift:108](../../App/Views/SettingsView.swift#L108)
- **P2 — Demo shares preferences and can interfere with the installed copy.** The appearance argument is launch-local, but changing Appearance or Auto Refresh writes to the shared defaults, which the demo also reads on startup. Demo actions can request a widget reload even though the snapshot write is skipped. With both copies running, a third launch can activate the demo instead of the lock holder. Give the capture build a distinct bundle ID, keep demo preferences in memory, and skip widget publication entirely. [HostMonitorStore.swift:34](../../App/State/HostMonitorStore.swift#L34), [HostMonitorStore.swift:410](../../App/State/HostMonitorStore.swift#L410), [ClearViewApp.swift:27](../../App/ClearViewApp.swift#L27)
- **P2 — Capture cleanup can kill a regular Debug session.** `pkill -f` matches the executable path as an unanchored regex and does not require a demo flag. A normal Xcode run from that build path is killed before capture starts. Launch the demo from dedicated DerivedData and capture and terminate only the PID started for that shot. [make.sh:19](../../scripts/launch-media/make.sh#L19)
- **P2 — Capture can abort or select the wrong window.** `awk … exit` can give `xcodebuild` a broken pipe under `pipefail`. After launch, the script gives the app six seconds and passes an empty window ID to `screencapture` if no window is ready. Drain the build-settings output and wait for the expected window with a timeout and a scene-specific error. [make.sh:19](../../scripts/launch-media/make.sh#L19), [make.sh:30](../../scripts/launch-media/make.sh#L30)
- **P3 — Demo window controls conflict with capture.** The tab hooks are demo-only and the checked-in History and Agents images show the intended tabs. In the menu scene, a server row opens the same menu-only window. The repeating timer can bring a closed window back and accumulates if the view reappears. Make the capture panel passive and bind any activation timer to the exact window’s lifetime. [ClearViewApp.swift:47](../../App/ClearViewApp.swift#L47), [MenuBarPopoverView.swift:128](../../App/Views/MenuBarPopoverView.swift#L128), [DemoMode.swift:53](../../App/State/DemoMode.swift#L53)
- **P3 — Copy overstates what’s shown.** The fleet image puts the VPN-unreachable node first and shows three attention items. The menu shows status for every server and CPU/RAM for reachable servers. The light node shows zero failed units. Update those alt texts, qualify the video’s “Docker containers on every server” by availability, and align the documented 30-second runtime with the scripted 29 seconds. [README.md:6](../../README.md#L6), [README.md:19](../../README.md#L19), [compose.swift:66](../../scripts/launch-media/compose.swift#L66), [make.sh:49](../../scripts/launch-media/make.sh#L49)

`bash -n` and `git diff --check` passed. Verification was read-only and static, including inspection of the committed screenshots.
