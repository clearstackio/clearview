# Review: blowfish-licence

- Reviewer: Codex (`CODEX_HOME=~/.codex.CS`, `codex exec --sandbox read-only`), told to read only files inside the
  repository.
- The change: the bundled Blowfish code (Citadel's `CCitadelBcrypt/blf.c`) is used under the three-clause BSD
  licence its author agreed to in 2021, instead of the 2007 four-clause header Citadel still ships. Open work 2
  before a binary release is marked decided.

## Rounds

| Round | Verdict | Blocking findings (P1/P2) |
| --- | --- | --- |
| 1 | PASS WITH CHANGES | 0 |
| 2 | PASS WITH CHANGES | 0 |

## Outcome

Round 1's P3s are fixed: both files name the OpenBSD revisions and the OpenSSH portable commit (158bf854, checked
on GitHub), say ClearView relies on the author's consent, and drop the unsourced section 7 claim. `NOTICE` now
points to `THIRD_PARTY_LICENSES.txt` for Citadel's bundled C code. The same note in the app's About tab is left
for a separate app change. Round 2's P3 is fixed: Citadel's file is a copy of OpenBSD `sys/crypto/blf.c`
revision 1.7, and the current `sys/crypto/blf.c` (revision 1.10) carries the three-clause text, checked on
GitHub. That fix and the rewrapped decision entry came after round 2 and were not reviewed again.

## Round 2 answer

**Round 2 verdict — PASS WITH CHANGES.** P1: 0 · P2: 0 · P3: 1.

- **P3** [THIRD_PARTY_LICENSES.txt:1764](/opt/apps/dev/clearstack/clearview/THIRD_PARTY_LICENSES.txt:1764) calls the old source “OpenBSD `blf.c` revision 1.7 (2007),” but the same paragraph identifies OpenBSD’s implementation as `lib/libc/crypt/blowfish.c`. Identify `blf.c` as Citadel’s filename and verify which upstream file the `1.7` revision belongs to before attributing it.

Both Round 1 findings are addressed. The license inventory and decision record name both OpenBSD revisions, cite OpenSSH portable commit `158bf854`, and explicitly say ClearView relies on Provos’s consent for the older Citadel copy. The section 7 dispute claim is gone. [THIRD_PARTY_LICENSES.txt:1767](/opt/apps/dev/clearstack/clearview/THIRD_PARTY_LICENSES.txt:1767) · [docs/decisions.md:124](/opt/apps/dev/clearstack/clearview/docs/decisions.md:124)

`NOTICE` identifies both bundled C components and points readers to `THIRD_PARTY_LICENSES.txt`. The About update remains outside this diff. [NOTICE:33](/opt/apps/dev/clearstack/clearview/NOTICE:33)

`git diff --check` passed. The review used the repository and the upstream commit wording you supplied.
## Round 1 answer

**PASS WITH CHANGES.** No P1 or P2 findings. The licence conclusion is sound for Provos’s Blowfish code in the pinned Citadel copy. The FSF classifies the advertising-clause BSD licence as GPL-incompatible and the three-clause version as GPL-compatible. Damien Miller’s November 29, 2021 OpenSSH sync records Provos’s consent to remove the clause. [FSF licence guidance](https://www.gnu.org/licenses/license-list.html) · [OpenSSH changelog, commit `158bf854`](https://sources.debian.org/src/openssh/1:9.2p1-2%2Bdeb12u7/ChangeLog/#L17025)

- **P3** · [THIRD_PARTY_LICENSES.txt:1764](/opt/apps/dev/clearstack/clearview/THIRD_PARTY_LICENSES.txt:1764) · [docs/decisions.md:126](/opt/apps/dev/clearstack/clearview/docs/decisions.md:126). Say that ClearView relies on Provos’s consent for his Blowfish code in the older Citadel copy. Name both upstream revisions, `include/blf.h` 1.8 and `lib/libc/crypt/blowfish.c` 1.21, and link the relicensing record. “Moved the file” blurs the distinction between the upstream change and Citadel’s shipped header. The Section 7 aside makes an unsourced claim about a dispute and can be dropped.
- **P3** · [NOTICE:33](/opt/apps/dev/clearstack/clearview/NOTICE:33) · [App/Views/SettingsView.swift:178](/opt/apps/dev/clearstack/clearview/App/Views/SettingsView.swift:178). The MIT label describes Citadel’s package licence, but both summaries omit its bundled C code. Point readers to `THIRD_PARTY_LICENSES.txt` for `CCitadelBcrypt`, as `NOTICE` already does for Sparkle’s bundled components.

The updated notice retains Provos’s copyright, the three conditions, the full disclaimer, and the implementation credit. The app’s resource configuration and release ZIP script both include it, satisfying the binary notice requirement as configured. Source redistributions must also retain the copyright, conditions, and disclaimer. [THIRD_PARTY_LICENSES.txt:1771](/opt/apps/dev/clearstack/clearview/THIRD_PARTY_LICENSES.txt:1771) · [project.yml:40](/opt/apps/dev/clearstack/clearview/project.yml:40) · [scripts/build-release.sh:179](/opt/apps/dev/clearstack/clearview/scripts/build-release.sh:179)

README, SECURITY, and LICENSE are consistent with the decision. The historical review entries can stay as written. `git diff --check` passed. This was a static review of the target tree. The exact Citadel source delivered with the release and the built archive remain unverified.