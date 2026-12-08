# Review: tooling-setup

- Reviewer: Gemini (agy, gemini-4-neon-medium, plan mode, sandboxed), the fallback while both Codex homes
  (~/.codex.CS, ~/.codex) are out of credits.
- Change: git diff 4b825dc642cb6eb9a060e54bf8d69288fbee4904 98583ffae754591afc84962abcad49270d57d64e
- Asked to check: Adds .gitignore (generated Xcode project, build output, keys, certificates and App Store Connect .p8 keys, OpenSSH key files, private docs/launch.md), .commit-areas (commit header areas) and bin/setup-skills (copied unchanged from the porchwright-skills template; installs the skills and the commit-msg hook). Check the ignore list hides nothing that must be committed (Package.resolved at the root, scripts, site, Packages/ClearViewCore/Package.resolved) and covers secrets and build output. Template issues in bin/setup-skills belong upstream.

## Answer

**Verdict: PASS**

No P1 or P2 issues found. `.gitignore` does not hide `Package.resolved`, `Packages/ClearViewCore/Package.resolved`, `scripts/`, or `site/`; it covers the generated Xcode project, build outputs, `docs/launch.md`, and the main secret/certificate formats. `.commit-areas` is well-formed, and `bin/setup-skills` is executable (`100755`).

### Findings

1. **P3 — `.gitignore`**: Misses OpenSSH FIDO/security-key private key defaults (`id_ed25519_sk`, `id_ecdsa_sk`) and PKCS#12 `.pfx` files (`*.pfx`). If one of these key/certificate files is placed in the working tree, `git add .` can accidentally stage it.
2. **P3 — `.gitignore`**: `.env.*` will silently ignore documentation/template files like `.env.example` if added later; adding `!.env.example` avoids requiring `git add -f`.
