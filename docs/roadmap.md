# Roadmap

What ClearView builds next and why. It is a plan, not a promise: it changes as we learn. Decisions behind
it are in [decisions.md](decisions.md); follow-ups to the first release are listed there under "Open work".

**Goal:** one Mac app that tells you, at a glance and without agents on the servers, whether your servers,
your Mac and your AI-agent work are healthy.

## Now: phase 1, first release

Version 0.1.0 was published on 2026-12-08. Finish what the first release left open. No new surfaces.

| Work | Status | Done when |
|---|---|---|
| Keep `hosts.json` across Xcode rebuilds; one running copy of the app | One copy built; rebuilds to check | Servers survive a rebuild; a second copy cannot overwrite the first one's changes |
| Main window, This Mac, servers over SSH, jump hosts | Built | No open bugs from the owner's daily use |
| Menu bar, as below | Built | Matches [design.md](design.md), Surface 2 |
| Widget, as below | Built | Matches design.md, Surface 3; shows data on a signed build |
| Release follow-ups (decisions.md, "After the first release") | Open | Each item closed or accepted in writing |

### Menu bar (enough for phase 1)

- Label: the status symbol and `online/total`; a warning triangle when any server is degraded or offline.
- Popover (320 pt): This Mac first, then one section per group with its `online/total`.
- One row per server: status icon, name, failed-units pill, then CPU % and memory %, or "VPN off", or the
  status in words.
- Clicking a row selects that server and opens the main window. Footer: Refresh, Open ClearView, Quit.
- Reads only the app's in-memory state; it never starts its own SSH work.

### Widget (enough for phase 1)

- Small, medium and large; read-only. Reads only the widget snapshot (signin-privacy.md, "Widget").
- The app writes the snapshot after each poll and each add, edit or delete, and reloads the widget when a
  status changes, otherwise at most every 15 minutes.
- Every size shows how long ago its data was updated (for example "Updated 1 min"), so old numbers do not look current.
- An unsigned build shows "Open ClearView" instead of data.

## Next: phase 2

| Work | Why |
|---|---|
| **ssh-agent sign-in** (parked 2026-12-07) | No passphrase after each launch; works with `ssh-add`, 1Password and Secretive keys. Needs a design review and a Paper frame first; not in the Mac App Store build |
| Menu bar: sort problem servers first, last-update time, a "Live" toggle | Find the broken server in one glance |
| Widget: a "stale" look when the data is older than 15 minutes (the widget sees only the data's time, not whether the app runs); pick which servers a widget shows | Old numbers must stand out, not only carry a time |
| Product gaps in decisions.md (Docker stopped state, missing metrics as zero, licence files from About) | Correct and complete what is shown |

## Later

Releases built and published by GitHub Actions on a tag (needs the signing secrets in GitHub), alerts, host
list export and import, Mac App Store build, more than one jump hop, an iOS/iPadOS companion.
