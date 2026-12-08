# Review: docs-first-release

- Reviewer: Gemini (agy, gemini-4-neon-medium, plan mode, sandboxed), the fallback while both Codex homes
  (~/.codex.CS, ~/.codex) are out of credits. The diff is reviewed in parts of about 90 KB.
- Change: git diff 35e5d9f90c40fc5b59f63e0d3031d92ea05d3453 babe3f10b3bb91aac606699273c0d24283a8fac5
- Asked to check (round 8): The project's documentation and licences for the first release (round 8). Parts 2 and 3 passed in round 7. Fixed since round 7: SECURITY.md now says the fallback key file is readable by the macOS user and other unsandboxed apps running as that user. Check: factual contradictions between documents, overstated security or privacy claims, private data, broken relative links, licence inconsistencies. Report only P1 and P2 issues. The blf.c advertising clause and LICENSE Section 7 placement are known open owner decisions; do not report them.

## Rounds

| Round | Verdict | Blocking findings (P1/P2) |
| --- | --- | --- |
| 1 | PASS WITH CHANGES (prompt truncated; answer not kept) | several, all fixed |
| 2 | PASS WITH CHANGES | 6 |
| 3 | FAIL | 8 (1 P1) |
| 4 | PASS WITH CHANGES | 3 |
| 5 | PASS WITH CHANGES | 3 |
| 6 | PASS WITH CHANGES | 2 |
| 7 | PASS WITH CHANGES | 1 |
| 8 | PASS | 0 |

## Outcome

Every P1 and P2 was fixed except one, not accepted with evidence: round 3's P1 said BoringSSL
(CCryptoBoringSSL in Swift Crypto) is under ISC, OpenSSL and SSLeay terms. In the pinned checkout every
BoringSSL file with a licence header carries Apache License 2.0, there is no separate BoringSSL licence
file, and the files without a header are generated assembly and `third_party/fiat` (MIT, Apache-2.0 or
BSD-1). Round 4 accepted this. Checked while answering it: SwiftNIO's llhttp and `sha1.c` are not linked
into the app (no such objects in the archive build, no symbols in the binary); `cpp_magic.h` is, so its
MIT text was added. P3 findings were fixed where they were cheap and true; the rest are left.

Known open owner decisions, excluded from every round: the `blf.c` advertising clause, and whether the
LICENSE Section 7 terms move to NOTICE.

## Round 8 answer


### Part 1 of 3: AGENTS.md CHANGELOG.md CONTRIBUTING.md LICENSE NOTICE README.md SECURITY.md

**Verdict: PASS**

No P1 or P2 issues found in Part 1 (`AGENTS.md`, `CHANGELOG.md`, `CONTRIBUTING.md`, `LICENSE`, `NOTICE`, `README.md`, `SECURITY.md`).

- **Round 7 fix verified:** `SECURITY.md` accurately states that the non-Secure-Enclave fallback key file (mode 600 in Application Support) is readable by the macOS user and other unsandboxed apps running as that user.
- **Cross-document consistency & claims:** Requirements, SSH/key/trust/Keychain behavior, AI-agent opt-in defaults, Windows scope, CI invocation, relative links, and `GPL-3.0-or-later` + Section 7(b)/(e) licence terms are consistent across all seven files, with no private data or overstated security/privacy claims.
- **Truncation:** Nothing looks truncated; all seven files end cleanly.

### Part 2 of 3: THIRD_PARTY_LICENSES.txt

**Verdict: PASS**

No P1 or P2 issues found in `THIRD_PARTY_LICENSES.txt`.

- **Truncation:** None — the diff adds all 2,206 lines and ends cleanly with the complete MIT license for `cpp_magic.h`.
- **Checks:** All listed packages include full license texts and required Apache 2.0 Section 4(d) `NOTICE` files (with `CCitadelBcrypt` and Sparkle's bundled external licenses included). No private data, broken links, or internal license contradictions found (excluding the known `blf.c` advertising clause decision).

### Part 3 of 3: docs/101.md docs/architecture.md docs/decisions.md docs/design.md docs/roadmap.md docs/signin-privacy.md

**Verdict:** PASS

**Findings:** None (no P1 or P2 issues found).

- Cross-document claims (sign-in, trust, jump hosts, fencing, privacy opt-in, storage permissions, Sparkle updates, widget snapshot, and open work) are consistent across all six files.
- No overstated security/privacy claims, no private data, no licence inconsistencies, and all relative links resolve to expected repository paths.
- **Truncation:** Nothing looks truncated; all six files end cleanly.


## Round 7 answer


### Part 1 of 3: AGENTS.md CHANGELOG.md CONTRIBUTING.md LICENSE NOTICE README.md SECURITY.md

**Verdict: PASS WITH CHANGES**

Nothing in this part appears truncated.

1. **P2 — `SECURITY.md` (line 26): Overstated isolation / contradiction with `docs/signin-privacy.md`**
   - Describes the fallback key location as `"ClearView's private Application Support folder, mode 600"`.
   - Because `ClearView` runs unsandboxed (`com.apple.security.app-sandbox = false`, lines 37 and 41), `~/Library/Application Support/ClearView` is not private to the app—mode `600` still leaves it readable by the macOS user and any other unsandboxed process running as that user.
   - This also contradicts the round-7 fix in `docs/signin-privacy.md` describing Application Support as readable by the macOS user rather than the app alone. Update the wording to match (e.g., `"an Ed25519 file in ClearView's Application Support folder, mode 600, readable by your macOS user"`).

### Part 2 of 3: THIRD_PARTY_LICENSES.txt

**Verdict:** PASS

**Findings:** None (no P1 or P2 issues found in `THIRD_PARTY_LICENSES.txt`).

**Truncation check:** Not truncated — all 2,206 lines of the diff are present and the file ends cleanly with the complete MIT license text for `cpp_magic.h`.

### Part 3 of 3: docs/101.md docs/architecture.md docs/decisions.md docs/design.md docs/roadmap.md docs/signin-privacy.md

**Verdict:** PASS

No P1 or P2 issues found in part 3 (`docs/101.md`, `docs/architecture.md`, `docs/decisions.md`, `docs/design.md`, `docs/roadmap.md`, `docs/signin-privacy.md`).

- **Round 6 fixes verified:** `docs/signin-privacy.md` accurately states that `~/Library/Application Support/ClearView` (mode `0700`) is readable by other unsandboxed apps running as the same macOS user (not the sandboxed widget), and qualifies compare-and-set to a single running app with a pointer to `docs/decisions.md` open work. This aligns with `docs/101.md`, `docs/architecture.md`, `docs/decisions.md`, and `docs/roadmap.md`.
- **Consistency, links, privacy, and licences:** No factual contradictions across the six documents, no overstated security or privacy claims (SSH response buffering and `ssh -G` `Match exec` behavior are accurately qualified), no private data, no broken relative links, and no licence inconsistencies (excluding the known `blf.c` / Section 7 open decisions).
- **Truncation:** Nothing looks truncated; all six files end cleanly.

Reviewed tree: 92e3d3c0d2900d3ef20b37d9cf744e4db4b1ac62

## Round 6 answer


### Part 1 of 3: AGENTS.md CHANGELOG.md CONTRIBUTING.md LICENSE NOTICE README.md SECURITY.md

**Verdict:** PASS

No P1 or P2 issues found in Part 1 of 3 (`AGENTS.md`, `CHANGELOG.md`, `CONTRIBUTING.md`, `LICENSE`, `NOTICE`, `README.md`, `SECURITY.md`).

- **Truncation:** None of the seven files appear truncated.
- **Checks:** Relative links, licence terms (excluding the known open `LICENSE` Section 7 placement and `blf.c` items), documentation-safe examples, and security/privacy claims are consistent across these files.

### Part 2 of 3: THIRD_PARTY_LICENSES.txt

**Verdict:** PASS

**Findings:**
None (no P1 or P2 issues found in `THIRD_PARTY_LICENSES.txt`; the `blf.c` advertising clause is excluded as a known open owner decision).

**Truncation:**
Nothing looks truncated — the diff covers all 2,206 lines and ends cleanly after the `cpp_magic.h` MIT license text.

### Part 3 of 3: docs/101.md docs/architecture.md docs/decisions.md docs/design.md docs/roadmap.md docs/signin-privacy.md

**Verdict:** PASS WITH CHANGES

Nothing in this part looks truncated.

1. **P2 — `docs/signin-privacy.md` (`## Saving`, line 133): overstated OS isolation claim.**
   States that `~/Library/Application Support/ClearView` (mode `0700`) is a folder *"which only the app reads."* Because the main app runs outside the App Sandbox (`docs/101.md`, `docs/decisions.md`), POSIX mode `0700` restricts access to the macOS user account—not to ClearView alone—so any other unsandboxed process running as the same user can read `hosts.json`, history, and (on Macs without a Secure Enclave) the ClearView Ed25519 private key file. This overstates privacy/security isolation and contradicts `docs/101.md` (line 226: *"only your macOS user can open (mode 700)"*). Clarify that `0700` restricts access to the macOS user (and keeps the sandboxed widget out).

2. **P2 — `docs/signin-privacy.md` (`## Trust`, line 71; `## Saving`, lines 138–140): unqualified single-writer / compare-and-set guarantee contradicts `docs/decisions.md` and `docs/architecture.md`.**
   `docs/signin-privacy.md` ("the contract the code follows") still states unqualified *"(one writer)"* and *"Every save is compare-and-set: the stored record must still be the one the edit started from"*. In round 6, `docs/architecture.md` (lines 36–37) was qualified to *"within one running app; two running copies are not yet prevented"* and `docs/decisions.md` (open work #6) notes that a second running copy can overwrite the first copy's saved changes. Add the same single-instance qualification and cross-reference in `docs/signin-privacy.md`.

Reviewed tree: ffd0c3d1f2d77bba716d250590c46f15da9c6192

## Round 5 answer


### Part 1 of 3: AGENTS.md CHANGELOG.md CONTRIBUTING.md LICENSE NOTICE README.md SECURITY.md

**Verdict (Part 1 of 3):** PASS

Nothing in this part looks truncated; all 7 files end cleanly, relative links resolve to expected root/`docs/` paths, no private data appears, and the round-4 fixes in `SECURITY.md` (`ssh -G` `Match exec` caveat, Linux/macOS capability-discovery scoping, and opt-in agent folder checks) are present and consistent with the other root docs.

### Findings

1. **P3 — [SECURITY.md](SECURITY.md) (Entitlements table, `com.apple.security.network.client`):** States the entitlement is used for SSH and "HTTPS to `clearstackio.github.io` for Sparkle update checks." If Sparkle downloads the signed release archive from another host (such as GitHub Releases), listing only `clearstackio.github.io` understates the outbound HTTPS destinations.
2. **P3 — [NOTICE](NOTICE) (`Third-Party Components`, `BigInt`):** Includes an inline, abbreviated MIT statement ("subject to the MIT License terms") for `BigInt`, whereas the other MIT dependencies (`Citadel`, `Sparkle`) list only the licence name and defer full licence texts to `THIRD_PARTY_LICENSES.txt`. Either handle `BigInt` the same way as the other MIT entries or include the verbatim MIT notice consistently.

### Part 2 of 3: THIRD_PARTY_LICENSES.txt

**Verdict: PASS**

No P1 or P2 issues found in `THIRD_PARTY_LICENSES.txt`. Nothing appears truncated (all 2,206 lines are intact through the closing line of the `cpp_magic.h` MIT notice), and no private data, broken links, or license contradictions are present.

### Findings

1. **P3 — `THIRD_PARTY_LICENSES.txt` (`CCitadelBcrypt` section header and spacing):** The `CCitadelBcrypt` section uses `=` banner lines instead of the `-` banner lines used by all other top-level sections, and omits the blank lines separating its closing disclaimer from the `Sparkle 2.10.1` separator below it.
2. **P3 — `THIRD_PARTY_LICENSES.txt` (`Sparkle 2.10.1` heading):** `Sparkle 2.10.1` is the only entry that hardcodes a version number in its heading; the remaining dependencies omit versions, making this heading prone to drifting out of sync on future updates.

### Part 3 of 3: docs/101.md docs/architecture.md docs/decisions.md docs/design.md docs/roadmap.md docs/signin-privacy.md

**Verdict:** PASS WITH CHANGES

Nothing in this diff appears truncated.

### Findings

1. **P2 — Contradiction on single-writer `hosts.json` safety and missing release blocker** ([docs/roadmap.md](docs/roadmap.md), [docs/architecture.md](docs/architecture.md), [docs/signin-privacy.md](docs/signin-privacy.md), [docs/decisions.md](docs/decisions.md))
   - `docs/roadmap.md` ("Now: phase 1, first release") lists *"Keep `hosts.json` across Xcode rebuilds; one running copy of the app"* as **Open** (*"a second copy cannot overwrite the first one's changes"*).
   - Meanwhile, `docs/architecture.md` ("Data flow") states unconditionally that `HostMonitorStore` *"is the only writer of `hosts.json` and of the widget snapshot"*, and `docs/signin-privacy.md` ("Trust", "Saving") relies on *"one writer"* + compare-and-set to prevent clobbering saves—which only holds within a single process while multiple copies can still run.
   - `docs/roadmap.md` also states that release blockers are listed under *"Open work"* in `docs/decisions.md`, but `docs/decisions.md` ("Before a public binary release") omits this open phase-1 item.

2. **P2 — Overstated crash-freedom claim for server output parsing** ([docs/signin-privacy.md](docs/signin-privacy.md), [docs/architecture.md](docs/architecture.md))
   - `docs/signin-privacy.md` ("Sign-in") claims *"Whatever a server prints, parsing never crashes"* and `docs/architecture.md` ("Rules the code keeps") states *"Parsing never crashes"*, citing the fuzz test.
   - A fuzz test does not prove an absolute guarantee, and `docs/decisions.md` ("Open work" #4) explicitly notes that Citadel's stream buffer is unbounded, so a server flooding output can still exhaust memory before the 512 KiB check runs. State what is actually true (parsers handle malformed input defensively and are fuzz-tested) and cross-reference the unbounded-buffer caveat.

3. **P2 — Conflicting statements on passphrase and key caching lifetime** ([docs/signin-privacy.md](docs/signin-privacy.md), [docs/101.md](docs/101.md))
   - `docs/signin-privacy.md` ("Sign-in") says *"An unlocked key is kept in memory (with its passphrase) while the file is unchanged... it is forgotten on a network change or a new ClearView key"*, but two bullets later says *"A passphrase is asked once per app session"*. Clarify whether the passphrase is also cleared on network change/key rotation (so it may be re-prompted) or retained for the session while only the unlocked key cache is cleared.
   - `docs/101.md` ("7. Security and storage") says ClearView *"reads one of your own Ed25519 keys from `~/.ssh` each time it connects"*, which contradicts the in-memory unlocked-key cache described in `docs/signin-privacy.md`.

4. **P3 — `docs/101.md` and `docs/architecture.md` out of sync with round-4 fixes** ([docs/101.md](docs/101.md), [docs/architecture.md](docs/architecture.md))
   - `docs/101.md` ("7. Security and storage") omits the Ed25519 fallback key file on Macs without a Secure Enclave and leaves ClearView's own key out of the *"Files on disk"* list in Application Support, unlike the updated `docs/architecture.md` ("Storage") and `docs/signin-privacy.md` ("ClearView key").
   - `docs/101.md` ("6. What happens during one poll", step 6) and `docs/architecture.md` ("Data flow", step 3) describe capability discovery generically for remote servers right after mentioning Linux, macOS, and Windows, without scoping it to Linux and macOS.

5. **P3 — Minor precision issues in privacy and update-signing wording** ([docs/design.md](docs/design.md), [docs/signin-privacy.md](docs/signin-privacy.md))
   - `docs/design.md` ("What a poll shows") labels AI-agent sessions and MCP servers as *"(opt-in)"* without noting that This Mac is on by default (opt-out), unlike `docs/signin-privacy.md` and `docs/decisions.md`.
   - `docs/signin-privacy.md` ("Settings") says Sparkle installs an update only if *"signed with the EdDSA key in the app"*; change to *"verified against the EdDSA public key in the app"* so it does not imply the private signing key is bundled in the app.

Reviewed tree: 6bd1319cbe70891310c4fe60aef43ca67d3c317e

## Round 4 answer


### Part 1 of 3: AGENTS.md CHANGELOG.md CONTRIBUTING.md LICENSE NOTICE README.md SECURITY.md

**Verdict:** PASS WITH CHANGES

1. **P2 — `SECURITY.md` (line 25): Overstated `(no shell, no network)` claim for `ssh -G`.**
   `SECURITY.md` states that `"Fill from ~/.ssh/config"` runs `/usr/bin/ssh -G -- <alias>` locally with `(no shell, no network)`, while `CHANGELOG.md` (line 26) confirms `Match` directives apply as in `ssh`. OpenSSH's `ssh -G` evaluates `Match exec "..."` directives in `~/.ssh/config` by invoking `/bin/sh -c`, which can run arbitrary local commands and make network requests. Qualify the claim: ClearView invokes `/usr/bin/ssh` directly without a shell and `ssh -G` makes no SSH connection, though OpenSSH still evaluates any `Match exec` directives present in the user's config.

2. **P3 — `SECURITY.md` (lines 63–68 vs. 97–101): Unqualified scope for Windows capability discovery.**
   Section 2 (`One-Shot Capability Discovery (First Connect per Remote Host)`) says POSIX `command -v` probes run on every remote host, which conflicts with Section 5 (`Remote Windows Hosts (over SSH)`): *"Nothing else runs on Windows yet."* Qualify Section 2 as Linux and macOS only (if Windows skips it).

3. **P3 — `SECURITY.md` (line 42): Narrow network scope for Sparkle.**
   The `com.apple.security.network.client` table row lists only `HTTPS to clearstackio.github.io for Sparkle update checks`, omitting the HTTPS download of the signed update archive itself (e.g., from GitHub Releases / the appcast enclosure host).

4. **P3 — `NOTICE` (lines 28–47): Inconsistent third-party licence references and paraphrased MIT notice.**
   Only the Sparkle entry references `THIRD_PARTY_LICENSES.txt`, while `BigInt` includes a non-verbatim paraphrased MIT permission sentence (`subject to the MIT License terms`) and `Citadel` lists only `— MIT License`. Reference `THIRD_PARTY_LICENSES.txt` once for all components in the section intro and remove the paraphrased MIT snippet on `BigInt` (leaving the full verbatim text in `THIRD_PARTY_LICENSES.txt`).

**Truncation check:** Nothing in Part 1 looks truncated; all 7 files end cleanly.

### Part 2 of 3: THIRD_PARTY_LICENSES.txt

**Verdict: PASS**

Nothing in this diff appears truncated (the file ends cleanly at the end of the `cpp_magic.h` MIT license text, matching the `+1,2206` hunk). No P1 or P2 issues found—license texts, Apache 2.0 `NOTICE.txt` reproductions, `CCryptoBoringSSL` / `third_party/fiat` explanation, `cpp_magic.h` MIT attribution, and Sparkle's bundled licenses are intact and free of private data or broken relative links.

Minor nits only:

1. **P3 — `THIRD_PARTY_LICENSES.txt`**: Inconsistent section delimiter for `CCitadelBcrypt`, which uses `===...===` borders while every other component section uses `---...---`.
2. **P3 — `THIRD_PARTY_LICENSES.txt`**: `Sparkle 2.10.1` is the only heading with a hardcoded version number; all other dependencies omit versions, making this header prone to going stale on a Sparkle update.
3. **P3 — `THIRD_PARTY_LICENSES.txt`**: `cpp_magic.h (SwiftNIO CNIOAtomics), from uSHET` (an MIT license text) is placed under the `Upstream NOTICE files (Apache License 2.0, Section 4(d))` section rather than as a bundled-code section like `CCitadelBcrypt`.

### Part 3 of 3: docs/101.md docs/architecture.md docs/decisions.md docs/design.md docs/roadmap.md docs/signin-privacy.md

**Verdict: PASS WITH CHANGES**

Nothing in this part looks truncated. No broken relative links, private data, or licence inconsistencies (excluding the known open `blf.c` / LICENSE Section 7 decisions).

1. **P2 — `docs/design.md` (line 9): Contradicts `SECURITY.md` by still promising exact commands.**
   States `The exact commands sent to servers: [SECURITY.md](../SECURITY.md).`, which conflicts with the round-3 fix removing the promise of verbatim commands from `SECURITY.md` and `README.md`. Update to describe `SECURITY.md` as documenting the probe commands/security model rather than "the exact commands".

2. **P2 — `docs/101.md` (lines 206–207): Contradicts `docs/signin-privacy.md` on opt-in agent discovery.**
   States unconditionally that on the first connection `Telemetry/EcosystemTelemetry.swift` checks for `"Docker, Incus, Colima, coding-agent folders and so on."`, whereas `docs/signin-privacy.md` (lines 169, 174–175) specifies that `collectAgents` defaults to `false` on remote servers and, when off, capability discovery contains no agent-directory lines. Qualify coding-agent folders as opt-in per server.

3. **P3 — `docs/architecture.md` (lines 73–74): Incomplete description of key storage in Application Support.**
   Lists `"ClearView's own key when the Mac has no Secure Enclave"` under `~/Library/Application Support/ClearView`, omitting that on Macs *with* a Secure Enclave the key's sealed blob is also stored in that same directory (`docs/signin-privacy.md`, lines 23 and 147).

Reviewed tree: d74d8ff6b28dc15db3a7147f6eabc5993f06e19a

## Round 3 answer


### Part 1 of 3: AGENTS.md CHANGELOG.md CONTRIBUTING.md LICENSE NOTICE README.md SECURITY.md

**Verdict:** PASS WITH CHANGES

Nothing in this part looks truncated; all 7 files end cleanly. No private data leaks, licence inconsistencies (excluding the known open owner decisions), or malformed relative links were found in these files (targets under `docs/` and `THIRD_PARTY_LICENSES.txt` will need to be present in the remaining parts).

### Findings

1. **P2 — `SECURITY.md` (lines 55, 61, 99–101, 115) & `README.md` (line 21): "Exact commands" claim overstated**
   - `README.md` promises *"The exact commands are in SECURITY.md"* and `SECURITY.md` heads the section *"Exact Zero-`sudo` Commands Executed"*, but three probe paths are only summarized:
     - **Coding Agents & MCP Servers** (`SECURITY.md` line 115) gives no commands at all—only *"Read-only inspection of recent session metadata and MCP config files under the SSH user's home directory (`~/.claude`, `~/.codex`, `~/.pi`, `~/.gemini`, `~/.config`, etc.)"*. Because `~/.config` and agent directories are sensitive, `etc.` undermines the auditability claim.
     - **Localhost optional discovery** (`SECURITY.md` line 61) mentions *"one fixed `/bin/sh` script"* without listing its commands (or stating that it uses the macOS commands from Sections 4 and 6).
     - **Remote Windows Hosts** (`SECURITY.md` line 99) abbreviates the script as `powershell -NoProfile -Command …`.
   - Fix: either document the exact commands/paths read (especially for the agent/MCP probe) or soften `README.md` and the `SECURITY.md` heading so they don't promise verbatim commands where summaries are given.

2. **P3 — `README.md` (line 17) & `CHANGELOG.md` (lines 21–22): Secure Enclave claim omits on-disk fallback**
   - `README.md` advertises Intel Mac support (line 27) and states unconditionally that ClearView uses *"a key ClearView keeps in the Secure Enclave"* (and `CHANGELOG.md` says *"a Secure Enclave ClearView key"*), whereas `SECURITY.md` (line 26) notes that Macs without a Secure Enclave fall back to an Ed25519 key file in Application Support (`mode 600`).
   - Fix: briefly note the fallback in `README.md` (e.g., *"in the Secure Enclave (or a private key file on Macs without one)"*) so users on older Intel Macs aren't misled about hardware-backed storage.

3. **P3 — `SECURITY.md` (line 28): "opt-in" lead-in contradicts "This Mac (on by default)"**
   - Line 28 leads with **`AI-agent details are opt-in:`** and then immediately says *"only for This Mac (on by default) and servers you switch on."*
   - Fix: tighten the lead-in to **`AI-agent details are opt-in per server:`** to match `CHANGELOG.md` (line 24) and `README.md` (line 20).

4. **P3 — `SECURITY.md` (line 59): minor wording typo**
   - *"mounted volumes, and network interface counters and disk read/write counters"* repeats `and`; change to *"mounted volumes, network interface counters, and disk read/write counters"*.

### Part 2 of 3: THIRD_PARTY_LICENSES.txt

**Verdict: FAIL**

Nothing in this part of the diff looks truncated (the file runs cleanly from the title banner through the end of `swift-log NOTICE.txt`).

### Findings

1. **P1 — `THIRD_PARTY_LICENSES.txt` (Upstream NOTICE files intro, lines ~1972–1974): Misstated license and missing license text for BoringSSL (`CCryptoBoringSSL`)**
   The file states: *"Swift Crypto bundles BoringSSL (CCryptoBoringSSL), whose files are under the Apache License 2.0 reproduced above."* That is factually incorrect. BoringSSL (`Sources/CCryptoBoringSSL/LICENSE` in `swift-crypto`) is not solely under Apache 2.0; it is distributed under a composite license consisting of the ISC license, the OpenSSL License, the Original SSLeay License, and additional third-party licenses/copyrights (e.g., Eric Young, The OpenSSL Project, Google). Those licenses require reproducing their copyright notices, conditions, and disclaimers in binary distributions. Replace the inaccurate Apache-2.0 claim with BoringSSL's actual `LICENSE` text from the resolved `swift-crypto` checkout.

2. **P2 — `THIRD_PARTY_LICENSES.txt` (Upstream NOTICE files section): Potentially missing `swift-nio-ssh` `NOTICE.txt`**
   The section claims to include *"The NOTICE files of the Apache-2.0 packages that ship one"*, listing `swift-nio`, `swift-crypto`, `swift-asn1`, and `swift-log`, but omits `swift-nio-ssh`. Upstream `apple/swift-nio-ssh` (from which `Wellz26/swift-nio-ssh` is forked) ships a `NOTICE.txt`. Verify the resolved `swift-nio-ssh` checkout and append its `NOTICE.txt` if present to satisfy Apache 2.0 Section 4(d).

3. **P2 — `THIRD_PARTY_LICENSES.txt` (`swift-nio NOTICE.txt`): Referenced third-party MIT/BSD-3-Clause license texts omitted**
   The verbatim `swift-nio NOTICE.txt` notes bundled components under MIT (`llhttp`, `cpp_magic.h`) and BSD-3-Clause (`sha1.c`/`sha1.h`, WIDE Project) and points to `LICENSE.<component>.txt` files in SwiftNIO's repository. If any of those SwiftNIO targets are linked into the distributed binary, the MIT and BSD-3-Clause license texts and disclaimers must be included directly rather than only referenced by URL.

4. **P3 — `THIRD_PARTY_LICENSES.txt` (`CCitadelBcrypt` header & repeated Apache 2.0 text): Minor formatting inconsistencies**
   - `CCitadelBcrypt` uses `===` separator lines while every other top-level package entry uses `---`.
   - `Sparkle 2.10.1` pins a version number in its heading while none of the other entries do.
   - The full 202-line Apache License 2.0 text (including the unfilled `Copyright [yyyy] [name of copyright owner]` appendix) is duplicated eight times verbatim.

### Part 3 of 3: docs/101.md docs/architecture.md docs/decisions.md docs/design.md docs/roadmap.md docs/signin-privacy.md

**Verdict: PASS WITH CHANGES**

Nothing in this part appears truncated, there are no broken relative links, and no private data (real hostnames, non-documentation private IPs, or personal emails/names) appears in these six files.

### Findings

1. **P2 — `docs/decisions.md` (lines 106–107): Stale licence open-work item contradicts round 3 changes**
   - Item 2 under *Before a public binary release* still lists *"Also add the `NOTICE.txt` texts of SwiftNIO, Swift Crypto, Swift ASN.1 and Swift Log"* as pending work, even though the upstream Apache `NOTICE` files were appended to `THIRD_PARTY_LICENSES.txt` in round 3. Remove the completed `NOTICE.txt` task (keeping the release-resolution inventory check if still open).

2. **P2 — `docs/101.md` (lines 13, 197–198) vs `docs/decisions.md` (lines 130–131): Unqualified Windows SSH support claim**
   - `docs/101.md` states as present fact that *"Other machines (Linux, macOS, Windows) are reached over SSH"* and that `MetricsAdapter.swift` detects Windows and picks its matching script and parser.
   - `docs/decisions.md` notes that Windows detection uses POSIX redirection, has not been verified against stock Windows OpenSSH, and does not yet show an unsupported-shell state when detection fails. Qualify Windows support in `docs/101.md` to match `docs/decisions.md` and the updated README claims.

3. **P2 — `docs/architecture.md` (line 62) vs `docs/decisions.md` (lines 110–112): Overstated SSH response memory cap**
   - `docs/architecture.md` lists *"Bounded work. One deadline per poll (5 s default, 2–15 s in Settings), 512 KiB per SSH response…"* under *Rules the code keeps*.
   - `docs/decisions.md` (open-work item 4) explicitly states that the 512 KiB cap is only checked *after* Citadel queues output in an unbounded stream buffer, so a flooding server can exceed the cap in memory. Qualify the claim in `docs/architecture.md` until ingress enforcement is implemented.

4. **P2 — `docs/101.md` (lines 12, 179–180) and `docs/architecture.md` (lines 44–45) vs `docs/decisions.md` (lines 52, 62, 114) and `docs/signin-privacy.md` (line 176): Contradiction on how This Mac is collected**
   - `docs/101.md` says This Mac is read *"directly, through macOS system functions"* and `docs/architecture.md` says it is *"collected in process by `LocalMacMetricsCollector`"*.
   - `docs/decisions.md` and `docs/signin-privacy.md` state that This Mac also spawns `/bin/sh` to run a local shell script (whose child processes are not stopped by the watchdog on timeout). Mention the local shell probe in `docs/101.md` and `docs/architecture.md` so the local execution surface is not understated.

5. **P3 — `docs/architecture.md` (line 67) and `docs/signin-privacy.md` (line 34): Overstated "never crashes" parsing claim**
   - Both assert unconditionally that *"Parsing never crashes"* / *"Whatever a server prints, parsing never crashes"* based on a fuzz test. Fuzzing increases confidence rather than proving impossibility; soften to describe it as fuzz-tested against random and malformed output.

Reviewed tree: 963b13527373034c7f61d809215ef2f5b750ce5b

## Round 2 answer


### Part 1 of 3: AGENTS.md CHANGELOG.md CONTRIBUTING.md LICENSE NOTICE README.md SECURITY.md

**Verdict (Part 1 of 3): PASS WITH CHANGES**

Nothing in this part appears truncated. No private data leaks or broken relative links were found in these files.

### Findings

1. **P2 — `README.md` (line 8) contradicts `SECURITY.md` (lines 97–101) on Windows server metrics**
   - `README.md` says `Servers (Linux, macOS, Windows): the same metrics plus failed systemd units and Docker containers`, referring to the previous bullet's full list (CPU, memory, disk, network, Docker, VMs, listening ports, local LLMs, AI coding-agent sessions, and MCP servers).
   - `SECURITY.md` states that Windows hosts run only one PowerShell command for computer name, OS caption/version, last boot, memory, and average CPU load — *"Nothing else runs on Windows yet."* (And `systemd` is Linux-only.) `README.md` overstates what Windows (and macOS for systemd) collects.

2. **P2 — `SECURITY.md` (lines 68, 111–115) contradicts its own opt-in guarantee for remote AI-agent probes (line 28)**
   - Line 28 (and `README.md` line 20) states AI-agent details are opt-in and only collected for This Mac and servers you switch on.
   - Section 6 (`Capability-Gated Ecosystem Probes (Only If Detected)`, line 115) lists `Coding Agents & MCP Servers` under probes that run "Only If Detected" without mentioning the per-server opt-in gate.
   - Section 2 (`One-Shot Capability Discovery (First Connect per Remote Host)`, line 68) also says first-connect discovery probes user-home coding-agent directories on remote hosts unconditionally, and mixes in `on This Mac also ~/.claude.<name>/projects` under the remote-host heading even though Section 1 says This Mac reads agent files in-process rather than via the discovery script.

3. **P3 — `CONTRIBUTING.md` (line 33) vs `AGENTS.md` (line 32) on safe IP ranges**
   - `CONTRIBUTING.md` instructs contributors to use `RFC 5737 / RFC 6598 placeholder addresses (e.g., 100.64.0.10, 192.0.2.10)`, while `AGENTS.md` specifies documentation-safe ranges (`192.0.2.x`, `203.0.113.x`, `example.net`).
   - RFC 6598 (`100.64.0.0/10`) is CGNAT space actively used by Tailscale (which ClearView monitors), not an IANA documentation range. If `100.64.x.x` is intentionally permitted for Tailscale test fixtures, both docs should state that consistently.

4. **P3 — `SECURITY.md` (line 59) omits disk read/write speeds claimed in `CHANGELOG.md` (line 27)**
   - `CHANGELOG.md` lists `This Mac details: disk read/write speeds`, but `SECURITY.md` Section 1 (`Localhost (macOS — This Mac)`) only lists CPU ticks, memory, swap, load averages, mounted volumes, and network interface counters for `LocalMacMetricsCollector` (no disk I/O API such as IOKit).

### Part 2 of 3: THIRD_PARTY_LICENSES.txt

**Verdict: PASS WITH CHANGES**

**Truncation check:** Nothing looks truncated — the diff runs to line 1931 and ends cleanly at the end of Sparkle's `SUSignatureVerifier.m` BSD-2-Clause notice.

**Findings**

1. **[P2] `THIRD_PARTY_LICENSES.txt` — Missing Apache 2.0 §4(d) `NOTICE.txt` attributions and bundled C-library licenses**
   - The five Apache-2.0 packages without the Runtime Library Exception (`swift-nio-ssh`, `SwiftNIO`, `Swift Crypto`, `Swift ASN.1`, `Swift Log`) only reproduce the generic Apache 2.0 text (with the unfilled `Copyright [yyyy] [name of copyright owner]` appendix) and omit the upstream `NOTICE.txt` attribution notices required on redistribution by Apache 2.0 Section 4(d) (unless those verbatim notices are already carried in the repo's top-level `NOTICE` file, in which case `THIRD_PARTY_LICENSES.txt` does not mention or cross-reference it).
   - In particular, `SwiftNIO` bundles third-party C components documented in its `NOTICE.txt` (e.g. `llhttp`, `CNIOSHA1`), and `Swift Crypto` bundles BoringSSL (`CCryptoBoringSSL`, used by `_CryptoExtras` / Citadel) whose OpenSSL/SSLeay/ISC/MIT/BSD notices are absent from this file.

2. **[P3] `THIRD_PARTY_LICENSES.txt` — Inconsistent section formatting and version pinning**
   - `CCitadelBcrypt` uses `====` (80 equals signs) as its header divider while every other top-level entry uses `----` (80 hyphens), and has only one blank line before the `Sparkle` divider instead of two.
   - `Sparkle 2.10.1` is the only entry with a pinned version number in its heading; the other 10 entries omit versions, so `2.10.1` will silently go stale on future Sparkle updates unless versions are either tracked consistently or omitted.

*(Note: No private data or broken relative links found; upstream author emails appear only inside verbatim open-source license texts. The `blf.c` 4-clause BSD advertising clause is excluded as a known open blocker in `docs/decisions.md`.)*

### Part 3 of 3: docs/101.md docs/architecture.md docs/decisions.md docs/design.md docs/roadmap.md docs/signin-privacy.md

**Verdict: PASS WITH CHANGES**

Nothing in this part looks truncated; all six files end cleanly. No private data (real hostnames, non-documentation private IPs, personal names/emails) or broken relative links were found in these files.

### Findings

1. **P2 — `docs/signin-privacy.md` (Jump host → Fill from `~/.ssh/config`, lines 120 vs. 124):** Self-contradiction on when `/usr/bin/ssh -G` runs. Line 120 says *"For the one picked, ClearView runs `/usr/bin/ssh -G <alias>`"*, while line 124 says it runs *"each time the add form opens (all aliases are resolved then, in parallel)"* (and line 125 filters the menu using those resolved settings). Because `ssh -G` executes `Match exec` commands from `~/.ssh/config`, this should state unambiguously that all aliases are resolved when the add form opens.

2. **P2 — `docs/signin-privacy.md` (Duplicate a server, lines 158–159 vs. Jump host → Duplicate, line 127):** Line 127 states *"The jump host, its sign-in and its pin are copied (it is the same jump host); the server's pin is not."* Lines 158–159 omit the jump host from the copied fields and state unconditionally *"Not copied: pin, AI-agent opt-in, history"*. Clarify as *"server pin"* and include the jump host (with its sign-in and pin) in the copied list.

3. **P2 — `docs/101.md` (Section 4, line 113):** States *"ClearView asks only for outgoing network connections"* under `.entitlements`, which contradicts `docs/signin-privacy.md` (line 195: *"Both targets carry the App Group entitlement `$(TeamIdentifierPrefix)io.clearstack.clearview`"*) and `docs/101.md` itself (line 225). Both targets also declare the App Group entitlement (and the widget declares App Sandbox).

4. **P3 — `docs/architecture.md` (Storage, lines 72–73):** Lists *"ClearView's own key when the Mac has no Secure Enclave"* in `~/Library/Application Support/ClearView`, omitting that on Macs *with* a Secure Enclave the key's sealed blob is also stored in that same folder (`docs/signin-privacy.md`, line 23).

5. **P3 — `docs/design.md` (Surface 1 → Required States, line 66):** Lists an empty-state action `Import ~/.ssh/config`, whereas `docs/signin-privacy.md` (lines 41, 119) describes `~/.ssh/config` as a per-host prefill inside the add form (*"Fill from `~/.ssh/config`"*), not a bulk import. Align the wording if there is no separate bulk importer.

6. **P3 — `docs/decisions.md` (Open work #2, line 105; Distribution, line 71):** Line 105 writes *"distributing ClearView under GPL-3.0"* instead of `GPL-3.0-or-later` (matching `LICENSE`). Also, line 71 justifies hosting release zips on GitHub Pages *"because release assets of a private repository are not public"*, which conflicts in tone with line 136's mention of *"outside contributors"* unless clarified as temporary while the repo is private.

Reviewed tree: 47097db81a002e12ea0ceb724b59407fd38b7ac5
