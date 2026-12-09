# Review: site-copy-button

- Reviewer: Codex (`CODEX_HOME=~/.codex.CS`, `codex exec --sandbox read-only`), repository files only.
- The change: the home page's Homebrew commands become a code block with a Copy button.

| Round | Verdict | Blocking findings (P1/P2) |
| --- | --- | --- |
| 1 | Request changes | 2 P2 |
| 2 | Approve with minor issues | 0 |

Round 1: a refused clipboard write now selects the text before asking for Command-C; each block has a status
region screen readers announce; one timer resets the feedback. Round 2's P3s are fixed after the round: the
commands keep a separate space for the wider button, and the buttons show only once JavaScript has attached them.

## Round 2 answer

**Verdict — Approve with minor issues.** No P1 or P2 findings. Static review of `aa61e9d` confirms that clipboard rejection selects the commands before prompting for ⌘C, each block updates its own `role="status"` region, and each message clears the previous reset timer. VoiceOver behavior was unverified.

- **P3 — Feedback can cover the command.** At a 320 px viewport, the wider `Press ⌘C` button overlaps the end of the first command in both blocks. Reserve a separate column for the button. [site/index.html](/opt/apps/dev/clearstack/clearview/site/index.html:96)
- **P3 — Copy is inert when JavaScript is disabled.** The buttons remain visible and focusable. Show them after their click handlers are attached. [site/index.html](/opt/apps/dev/clearstack/clearview/site/index.html:151)
## Round 1 answer

**Verdict — Request changes.**

- **P1** None.
- **P2** If `writeText()` rejects, the button says “Press ⌘C” without selecting the command. Use the same selection fallback for a rejected write and an unavailable Clipboard API. [site/index.html](/opt/apps/dev/clearstack/clearview/site/index.html:293)
- **P2** The Copy buttons have clear accessible names, but those names stay fixed when the visible text changes. Screen-reader users get no announcement of success or manual-copy instructions. Put the feedback in a `role="status"` region. [site/index.html](/opt/apps/dev/clearstack/clearview/site/index.html:288)
- **P3** Rapid clicks leave overlapping reset timers, so an earlier click can clear the latest feedback prematurely. Cancel the previous timer before starting another. [site/index.html](/opt/apps/dev/clearstack/clearview/site/index.html:290)

The `<pre><code>` markup and native buttons are appropriate. The page uses same-origin assets and inline JavaScript. External URLs are navigation links. A local JavaScript check exercised success, the insecure-context fallback, and clipboard rejection for both buttons.