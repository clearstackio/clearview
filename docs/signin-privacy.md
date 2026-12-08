# Sign-in & Privacy

How ClearView signs in to servers, decides which servers to trust, and what it collects. The screens are on the
Paper page "Sign-in & Privacy". This note is the contract the code follows.

## Goals

- No Keychain prompts and no scary permission dialogs. ClearView never touches the Keychain.
- Two ways to sign in, both familiar to people who already use `ssh`.
- A server is trusted only after the person has seen its fingerprint, or because `~/.ssh/known_hosts`
  already trusts it.
- AI-agent and MCP details are collected from This Mac by default, and from a server only after it is
  switched on for that server.
- The widget sees only what it draws.

## Sign-in

`HostConfig.signIn` is one of:

| Case | What it means | Where the secret lives |
| --- | --- | --- |
| `.sshKeyFile(path)` | "Use my SSH setup": an Ed25519 key already in `~/.ssh` | The person's own file. ClearView stores only the path and reads the file when it connects. |
| `.clearViewKey` | "Create a ClearView key" | A Secure Enclave P-256 key. Its sealed blob is saved in ClearView's Application Support folder and only this Mac's Secure Enclave can use it. Macs without a Secure Enclave get an Ed25519 key file in the same private folder (mode 600) instead. Nothing is written to `~/.ssh`. |

- Key files: Ed25519 only, unencrypted or passphrase-protected (`aes256-ctr` / `aes128-ctr` + `bcrypt`, what
  `ssh-keygen` writes, up to 10,000 rounds; the default is 16). ClearView reads the `openssh-key-v1` file itself; the SSH
  library's own reader stops at 31 rounds. RSA and ECDSA files and other ciphers are refused with a plain
  message that is different from "wrong passphrase" and points to "Create a ClearView key".
- RSA is not supported: the SSH library signs RSA only with SHA-1 (`ssh-rsa`), which OpenSSH 8.8 and later
  refuse, and `rsa-sha2-256` would need changes inside the SSH library.
- An unlocked key is kept in memory while the file is unchanged, so a slow unlock happens once; it is
  forgotten on a network change or a new ClearView key, and unlocked again from the remembered passphrase. Unlocking never runs on the main
  thread or inside the SSH pool.
- Parsers treat server output as hostile: a fuzz test feeds random and malformed output to every parser,
  also as a follow-up poll. Memory use for a flooding server is still open (decisions.md, open work). Nothing a server prints is ever put into a later command.
- A passphrase is asked once per app session, kept in memory only after it unlocked the key, never
  written anywhere. A wrong one is not kept; the person can try again. Every locked key a server uses is asked
  for, one at a time.
- The public key shown to the person is always derived from the signing key ClearView loaded, never from
  a comment or a `.pub` file. A private key is never copied to the clipboard.
- `~/.ssh/config` prefills the form with what `ssh -G` resolves for the chosen alias (see "Jump host"). It is
  never written.
- ssh-agent is not used.

## Trust

Each host stores the key the person confirmed together with the endpoint it was confirmed for:
`HostConfig.hostKeyPin = (endpoint, fingerprint)`. A pin whose endpoint differs from the host's current
address and port is ignored, so editing the address can never carry trust to another server. Trust and config
live in the same `hosts.json`, so one atomic write commits both. Each host record has its own pin; confirming
one record never changes another, even one with the same address.

Checks, in order, every time a server shows its host key (fresh connections only):

1. `~/.ssh/known_hosts` `@revoked` entry whose host patterns match (exact, hashed, `*` / `?` wildcards,
   `!` negations, as OpenSSH matches them) and whose key is this key → refused. Nothing overrides this.
2. A `@cert-authority` entry that matches → refused: certificates are not supported, and such a host is not
   treated as first contact.
3. The host's pin for this endpoint. Match → trusted. Different → refused as "server key changed", and the
   new key is returned for the person to confirm.
4. `~/.ssh/known_hosts` plain entries, same matching. Any matching entry with this key → trusted. Matching
   entries but none with this key → refused.
5. Nothing known → refused, and the key is returned as a `HostKeyObservation(endpoint, fingerprint,
   replacing)`.

- `~/.ssh/known_hosts` is read directly: "no such file" means empty; any other error refuses.
- The refusal happens during key exchange, before user authentication and before any command runs.
- Polling never trusts anything new. Only the person's "Trust and connect" does, and a key is saved only
  after a fresh connection with it succeeded in the sheet. A key whose fresh connection failed (revoked,
  different again, sign-in refused) is never saved.
- Committing a confirmation is compare-and-set on the main actor (one writer): the observation's endpoint
  must equal the config being saved, and the record's current pin must still equal `observation.replacing`.
  A test result from an older draft is ignored.
- Fencing, so stale work never survives a change:
  - One fence, shared by the app, the poller and the SSH pool: a revision per host and an epoch for
    "everything". The app bumps it synchronously, before anything else, on every save, agents switch and
    delete of a host (revision), and on a new ClearView key or a network change (epoch). Sessions are then
    closed.
  - The app takes a stamp of the fence together with each host's config and hands both to the poller, which
    carries the stamp to every command. The pool refuses a command whose stamp is no longer current (again
    right before the command goes out), never reuses a session that signed in under an older stamp, the
    host-key check fails a stale handshake before sign-in, a change during sign-in is caught right after (the
    connection is closed before it runs anything or enters the pool), and a result that comes back after a
    change is dropped.
  - Closing everything takes all sessions out of the pool before closing any, so none is reused meanwhile.
- ClearView never writes `~/.ssh/known_hosts`.

## Jump host

A server that is only reachable through another one (OpenSSH `ProxyJump`) gets one jump host:
`HostConfig.jump = JumpHost(hostname, port, username, signIn, hostKeyPin)`. One hop only.

- **Connecting.** ClearView signs in to the jump host, opens a `direct-tcpip` channel from it to the server's
  address and port (as the jump host sees them, for example a private address), and runs the SSH handshake
  with the server over that channel. Commands run only on the server; ClearView never runs anything on the
  jump host. The jump host does see the server's address and port. Both hops share the poll's one deadline
  and the host's one fence stamp; the fence is checked again after the jump host signs in, before the channel
  is opened, and after the server signs in.
- **Cleanup.** The jump connection is owned by the attempt that made it: it is closed if the second hop
  fails, times out, is cancelled or turns out stale, and a connection that finishes after its attempt gave up
  is closed when it arrives. A pooled session holds both connections, is reused only while both are
  connected, and closing it closes the server connection, then the jump host's.
- **Sign-in.** The jump host has its own sign-in: "Same as server" (`signIn == nil`, the default), another
  Ed25519 key file, or the ClearView key, each with its own user. Each hop gets its own sign-in offer. A
  locked key is asked for like any other, one at a time.
- **Trust.** Each hop is checked on its own, with the same rules as any server: `known_hosts` names each hop
  by its own name and port, or a pin the person confirmed for that hop's endpoint (`JumpHost.hostKeyPin`,
  ignored once the jump host's address or port changes). The jump host's key is checked before ClearView
  signs in to it; the server's key before ClearView signs in to the server. A private address is checked
  under that address, so the same private address in two networks shares a `known_hosts` entry.
- **Confirming.** A `HostKeyObservation` says which hop it is for (`role: .server` or `.jump`). A first
  connection may need two confirmations, jump host first. A confirmation is saved only after a fresh
  connection with it succeeded; committing is compare-and-set per hop, refuses two observations for one hop,
  and refuses a `.jump` observation for a server without that jump host. Pins in the draft are never trusted.
- **States.** "Check VPN" and the local-network heads-up use the first hop's address (the jump host when there
  is one), because that is what this Mac reaches.
- **Fill from `~/.ssh/config`.** The menu lists every concrete `Host` alias, also from `Include`d files. Each time
  the add form opens, ClearView runs `/usr/bin/ssh -G <alias>` for every alias, in parallel (no shell, the alias
  as one argument after `--`), so
  every rule OpenSSH applies (`Host *`, `Include`, `Match`, first value wins, `%h`) is applied exactly. If it
  names a `ProxyJump` with one hop, the jump host is resolved the same way (`ssh -G` on it; a `user@` or
  `:port` in `ProxyJump` wins). `ssh -G` never connects, but it does run `Match exec` commands from the
  person's own config, as `ssh` does.
  A key is filled in only when it is Ed25519. Only hosts ClearView can connect to are listed: an alias whose resolved
  settings need more than one hop or `ProxyCommand` is left out. The form only offers what ClearView supports.
- **Duplicate.** The jump host, its sign-in and its pin are copied (it is the same jump host); the server's pin
  is not.
- **Not supported:** more than one hop, `ProxyCommand`, ssh-agent. The Mac App Store target cannot run `ssh`;
  it will need another way to read `~/.ssh/config`.

## Saving

- All files live in Application Support (`~/Library/Application Support/ClearView`, mode `0700`), which only
  your macOS user can open; other unsandboxed apps running as you can read it, the sandboxed widget cannot.
  Only the widget snapshot goes in the App Group container.
- `hosts.json` has `schemaVersion: 1`. Any other version, or repeated host ids, refuses to load and refuses
  to overwrite.
- Every save is compare-and-set: the stored record must still be the one the edit started from (none when
  adding), so an edit window opened before a newer change (for example agents switched off in Settings) is
  refused instead of undoing it. Only one copy of the app runs at a time (`SingleInstanceLock`), so no other
  writer can get in between.
- In-memory state changes only after the write succeeds; errors go back to the sheet or the window banner.

## ClearView key

- Secure Enclave available: create a P-256 key there. If creation fails, report it; never fall back to a
  file on a Mac that has a Secure Enclave.
- No Secure Enclave: an Ed25519 key file in the private folder, mode `0600`. Loading refuses the file (or the
  sealed blob) unless it is a regular file (not a symlink, not a FIFO), owned by the user, mode `0600`; the
  checks and the read use one open file, so it cannot be swapped in between.
- New keys are written under a temporary name (`O_EXCL|O_NOFOLLOW`, set to `0600` whatever the umask),
  read back with the same checks `load` uses, and only then moved into place. A first key never overwrites anything at the final path. Replacing ("Create
  new ClearView key") keeps the old key working until the new one is in place, then closes every session.
- A key ClearView cannot use (a sealed blob from another Mac, a file with the wrong owner or mode) is reported
  in Settings → Sign-in, which offers "Create new ClearView key…"; it is never silently replaced.

## Duplicate a server

Right-click → Duplicate… opens the add sheet with: group, user, port, sign-in, monitoring and the jump host
(with its sign-in and pin) copied; name "<name> copy"; address field focused. Not copied: the server's pin,
AI-agent opt-in, history. Connect
is disabled until the address changes. If the new server shows the same host key as the original, the
confirmation shows the shared fingerprint and explains that the server was probably cloned with its SSH
host keys, which should be regenerated on it (no command is shown: it depends on the server).

## Privacy

- `HostConfig.collectAgents` (servers default `false`). This Mac's setting is a user default, on by default.
- The live setting is one shared switch per host that the app flips synchronously, together with the host's
  fence (see Trust), before it saves or shows anything. The poller reads the switch when it builds each
  command, and a command built before the change is refused by the pool at its last check, right before
  Citadel opens the command's channel. Late results are dropped, and agent/MCP data is dropped from any
  snapshot of a host that is off.
- The limit: a command that passed that last check just before the switch can still be sent after it, while
  its channel opens (about one round trip). Its result is dropped and nothing more is sent. Closing that window needs Citadel to open a channel and send its request as separate steps
  (decisions.md, open work 4).
- When off, neither capability discovery nor the probe script contains agent-directory, agent-process,
  agent-session or MCP lines; listening ports carry no "MCP" label and no agent names are shown.
- This Mac's shell script never contains agent or MCP lines. Agent and MCP files are read in the app, and the
  switch is checked again before each folder and each file (also when looking for agent folders), so
  switching off stops every read not yet made.
- The add/edit sheet's connection test never collects agent details. Each test has its own fence, bumped when
  the draft changes or the sheet closes, so an abandoned test sends nothing more.
- The opt-in is for one destination. Duplicating a server switches it off; so does an edit that changes the
  address, port, user or jump host (`HostConfig.sameDestination`). The sheet shows the switch going off, and
  the person can switch it on again before saving.
- When on: session names, counts, last-active times, and MCP server names, transport and status. For an HTTP
  MCP server the port number is read only to tell whether it is running; no MCP command, URL or host is
  collected.
- Settings → Privacy lists This Mac and each server with a toggle, and "Show commands" shows a sample of the
  read-only script ClearView sends to a Linux server.

## Local network heads-up

Advisory only. Before the first test to an address that looks local (RFC 1918, link-local, `.local`), the
sheet shows a card saying macOS may ask to allow local network access. Shown once.

## Widget

`WidgetSnapshot`: per server only id, display name, status, CPU %, memory %, disk %, running containers, and
the update time. No hostnames, users, sign-in, fingerprints or agent data.

The app (main actor) writes it from its current hosts and snapshots: after applying a poll, and after every
add, edit and delete, even while polling is paused. The poller never writes it, so a late batch cannot
bring back a deleted host or an old name.

Both targets carry the App Group entitlement `$(TeamIdentifierPrefix)io.clearstack.clearview` (team-prefixed,
so macOS does not ask about other apps' data), and both Info.plists carry the same value under
`ClearViewAppGroup`, which is what the code opens. With `DEVELOPMENT_TEAM`, `scripts/build-release.sh` signs
both bundles with Developer ID for that team, then reads each bundle's signed entitlements and Info.plist and
checks that both name exactly `<TEAM>.io.clearstack.clearview`. Owner check on the packaged Developer ID build: the installed widget shows a
changed value, and no prompt appears. Unsigned builds have no team prefix; the widget then shows
"Open ClearView" instead of data.

## Settings

General (appearance, refresh, timeout, Docker default, Open at login, updates), Sign-in (key files in use,
the ClearView key with "Copy public key" and "Create"), Privacy, About.

Updates: Sparkle fetches `https://clearstackio.github.io/clearview/appcast.xml` once a day when automatic
checks are on (Sparkle asks on second launch), and on "Check for Updates…". The request goes to GitHub
Pages and carries the app's name and version and Sparkle's version (its User-Agent), plus the Mac's IP
address as any web request does; system profiling is off. Sparkle installs an update only if its signature checks
against the EdDSA public key in the app, or, during a key rotation, with the same Developer ID.

## Tests

Functional tests in ClearViewCore only, no UI tests: known_hosts matching (wildcards, negations, hashed names,
revocation over a pin, certificate authorities, unreadable file), trust decisions, pins bound to endpoints,
compare-and-set commit, stale edits, a real write failure, schema and duplicate refusal, key files (plain,
encrypted, 100 bcrypt rounds, refused types and ciphers), public-key derivation, the ClearView key (permissions, symlink refused, replacement), scripts
and This Mac reads with agents off (also when switched off partway), an opt-out during a poll, and an
in-process SSH server: an unknown key gets no sign-in request and no command; a confirmed key connects; a
changed pin and a swapped server key are refused before sign-in; a global reset during a first sign-in means
nothing runs; a command stamped before a change is refused; a session from before a change is not reused; a
poll handed an old stamp sends nothing. Jump hosts: `~/.ssh/config` through the real `ssh -G` (`Host *`,
`Include`, ProxyJump aliases and `user@host:port`, several hops and ProxyCommand left out), per-hop commit
rules, duplicate and overlay, a connection test that keeps the jump host, and two in-process SSH servers (the
jump host forwarding): an unknown jump key gets no sign-in anywhere; then the server's unknown key gets no
sign-in to the server; with both trusted the command runs only on the server and the session is reused; after
a change both hops sign in again; a change while signing in to the jump host sends nothing on; a swapped jump
key is refused as changed; a `@revoked` jump key is refused before sign-in; a server that hangs behind the
jump host times out, or is cancelled at once, and the jump connection is closed either way. Signing, the widget's App Group and the absence of prompts are
checked by the owner on a signed build.
