# ClearView — Product and GUI design

**Goal:** a simple, opinionated, 100% Apple-native monitor for Linux, macOS and Windows hosts over SSH, and for
This Mac.
**Scope now:** macOS app: main window, menu bar and read-only desktop widgets.
**Later:** an iOS/iPadOS companion sharing `ClearViewCore` (no target yet).

How it is built: [architecture.md](architecture.md). Sign-in, trust and privacy:
[signin-privacy.md](signin-privacy.md). What runs on servers and what it reads: [SECURITY.md](../SECURITY.md).
The approved screens are in Paper (`ClearStack | ClearView`).

## Networks and states

- Accept IPv4/IPv6, DNS names, RFC 1918, Tailscale/Defined overlay addresses (`100.64.0.0/10`) and short
  MagicDNS / Defined names (`gitlab`, `db-01`). Use the system resolver only, so split DNS works.
- Never call a server "down" when the VPN is off: an unreachable overlay address or `.ts.net` name shows
  "Check Tailscale / Defined VPN".
- macOS may ask to allow local network access; the add sheet warns before the first test to a local address.

## What a poll shows

Host and OS, uptime, load, CPU % and I/O wait, memory and swap, disks and mounts, disk and network rates,
temperature when exposed, top processes, failed systemd units, Docker containers with their resource use, and,
when detected, VMs, listening ports, local LLMs and (opt-in) AI-agent sessions and MCP servers. Rates are
deltas between polls ("Sampling…" on the first poll, never a fake 0 %). Every block degrades on its own.

A listening port is named by its process when the server shows it (only the signed-in user's own processes,
without `sudo`), else by the Docker container that publishes it (`ctr`), else by the usual service on that
port in muted italics with a "?" (a guess), else "listen".

## GUI design contract (Apple HIG)

**Visual Direction:** Crisp native macOS operational (Activity Monitor meets Apple Network Utility).
**Strict Anti-Patterns (Rejected):** No generic purple/indigo gradients, no oversized `rounded-2xl` card padding, no shadow-heavy stacks, no color-only status indicators, no fake placeholder metrics.

### Design Tokens (macOS Semantic System Tokens)
- **Surfaces:** Native vibrancy (`NavigationSplitView` sidebar material, `.background(.windowBackground)` / `.fill(.quaternary)` subtle metric tiles with `1px` `.separator` hairlines, `8pt` corner radius).
- **Typography:** System `SF Pro` for labels + `.monospacedDigit()` on **all** numbers, percentages, latencies, and uptimes; `SF Mono` (11–12pt) for raw snapshot / host addresses / systemd unit names.
- **Spacing Scale:** `4 / 8 / 12 / 16 / 20pt` strict multiples.
- **Status Semantics (Always Icon + Color + Text):**
  - Online: `checkmark.circle.fill` + `.green`
  - Degraded: `exclamationmark.triangle.fill` + `.orange`
  - Overlay/VPN Unreachable: `network.slash` + `.orange` (secondary tone)
  - Offline: `xmark.circle.fill` + `.red`
  - Sign-in / host key not trusted: `key.slash.fill` + `.red`

### Surface 1: Main Window (`NavigationSplitView`, default `920×620`, min `740×480`)
- **Sidebar (`240pt`):**
  - Top pinned item: **All Nodes** (fleet overview across every node).
  - **Node Groups & Multi-Select:** Collapsible disclosure sections with group health counts (e.g., `PRODUCTION 2/2`, `EDGE & LAB 1/2`), backed by an optional `group: String?` on `HostConfig`. Clicking a **Node Group** header OR **multi-selecting 2+ nodes** (`⌘-click` / `⇧-click`) opens the **Group / Multi-Node Overview** in the detail pane (aggregate rollup strip: Avg CPU, Combined RAM, Docker Fleet; side-by-side node cards with sparklines, RAM/Disk bars & Docker preview; plus an aligned comparison table and `Cards | Table` toggle).
  - Node list: each row shows Status SF Symbol, Node Name, subtle overlay tag (`TS` / `DN`), and right-aligned tabular CPU%.
  - Bottom toolbar: `+ Add Node`, last-poll relative timestamp, `Refresh` (`⌘R`).
- **Detail Pane (Selected Node):**
  - **Header bar:** Node name, `user@host:port` (click to copy), OS/kernel pill, uptime, latency (`12 ms`), **`Snapshot | History`** tab switch, selectable **`Live` (Realtime 2s)** toggle pill, **`Auto: 15s ▾`** interval dropdown (`Off`, `5s`, `15s`, `30s`, `60s`), manual **`↻` Refresh** (`⌘R`), and `Edit`.
  - **History Tab (local sample history when available):** Time range selector (`15m | 1h | 6h | 24h`) backed by a lightweight local per-node sample ring buffer/log on disk (zero remote DB/agent). Shows Swift Charts time-series for **CPU & I/O Wait (%)** (Avg/Peak/Min), **Memory (%)**, **Net & Disk I/O**, and an **Availability & Events** timeline bar (e.g. container restarts, reachability drops). Progressively degrades cleanly to *"Collecting history…"* when fewer than 2 samples exist.
  - **Inline Status Banner (conditional):** Shown for `overlayUnreachable` ("Check Tailscale / Defined VPN"), `authError` ("Review host key / sign-in"), or `offline` ("Last seen 4m ago · Retry").
  - **Visual Strip (4-up responsive grid):**
    1. **CPU:** `Swift Charts` `LineMark` + subtle `AreaMark` sparkline, large tabular `%`, load avg `0.42 0.38 0.31`, core count.
    2. **Memory:** Horizontal capacity bar (`Gauge` / custom bar), `Used / Total GB`, `%`, swap readout.
    3. **Disk:** Root `/` + top watched mounts capacity bars with `%` and free GB.
    4. **Network:** Dual-line RX/TX sparkline + tabular `↓ KB/s  ↑ KB/s`.
  - **Text & Structured Section (Bottom):**
    - **Mounts Table:** Native macOS `Table` / aligned grid (`Mount`, `Filesystem`, `Used`, `Available`, `Total`, `Use%`).
    - **Systemd Health:** Green `0 failed units` badge, or selectable list of failed unit names (with copy button).
    - **Raw Text View Toggle:** Monospaced, copyable plain-text summary of the current snapshot for pasting into tickets/chats.
- **Required States:** Empty (0 nodes → `+ Add Node`; the add form has "Fill from ~/.ssh/config"), Initial Connecting (skeleton rows, no jitter), Offline, Overlay Unreachable, host key not trusted yet or changed (confirm in the edit sheet).
- **Accessibility:** Full keyboard navigation (`↑/↓` sidebar, `⌘R` refresh, `⌘N` add node, `⌘,` settings), VoiceOver labels combining metric name + value + status, WCAG AA contrast in Light & Dark modes.

### Surface 2: Menu Bar (`MenuBarExtra`, `.window` style, `320pt` wide)
- **Menu Bar Item:** `gauge.with.dots.needle.33percent` SF Symbol + tabular `3/3` (switches to `exclamationmark.triangle.fill` when any node is degraded/offline).
- **Popover:** This Mac first, then one section per group with its `online/total`. Compact scannable rows (Status icon, Node Name, failed-unit pill if >0, CPU%, RAM%; `VPN off` or the status in words when not reachable). Clicking a row opens & focuses the Main Window on that node. Footer: `Refresh`, `Open ClearView`, `Quit`.

### Surface 3: Desktop widgets (WidgetKit, read-only)
- Reads the minimal widget snapshot the app writes (see signin-privacy.md, "Widget"); it never connects to a
  server. Its Refresh button only reloads the timeline.
- **Small:** servers online (`3/4`), running containers and the update time.
- **Medium:** up to 4 servers (status, name, CPU, RAM, disk) and the update time.
- **Large:** up to 6 servers with a memory bar and the update time.
- With no snapshot yet, every widget size says "Open ClearView"; unsigned builds (no App Group) add that the
  widget needs a signed build. The widget only reads the App Group folder; the app creates it.
- Supports `.fullColor`, `.accented` (`.widgetAccentable()`) and `.vibrant` rendering.
