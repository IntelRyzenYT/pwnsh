# pwnsh — overview

A jailed-iOS terminal emulator. On launch it detects the iOS version, picks the
best available filesystem-access method for that build, and drops you into a
shell where `cd`, `ls`, `cat`, `cp`, `rm`, `grep`, `find`, etc. run against the
real filesystem instead of the app's sandbox container. If no method supports
the build, it shows an "unsupported" screen and never opens a shell — there is
no sandboxed fallback mode.

Educational / own-device use. pwnsh **wraps existing, published open-source
techniques** — it does not implement new exploits. Each access method is an
integration stub with a clearly marked bridge point where the upstream code is
dropped in. The research item (`cache_redirect`) is inert.

---

## How it's built (4 layers)

1. **Terminal UI (SwiftUI)** — scrollable ANSI-coloured output, input line with
   autocomplete + history, multi-tab sessions, a status bar (iOS version /
   method / access indicator), and the unsupported screen.
2. **Shell engine (pure Swift)** — every command is reimplemented in Swift (no
   `/bin/sh` on jailed iOS). Tokenizer handles quotes, `$VAR`, pipes `|`,
   redirects `>`/`>>`, and `;`. Aliases + history persist to the app's own
   container.
3. **Access broker** — `MethodRegistry` ranks methods by access level and picks
   the best one for the detected `IOSVersion`; returns `nil` (→ unsupported)
   when nothing matches.
4. **Method implementations** — integration stubs for each technique, plus the C
   bridge (`bad_query.c` / bridging header) ready for the C-based method.

Every command runs through one `FileHandle` protocol. Each method's `activate()`
does only the method-specific step (consume the sandbox extension / confirm
root); after that, ordinary POSIX calls work, so the whole shell is identical no
matter which method got us in.

---

## Access methods and what each unlocks

| Method | Credit | iOS builds | Unlocks |
|---|---|---|---|
| **jailbreak** (bridged per build) | public jailbreak | **≤ 18.x**, **26.0 / 26.0.1** | **true root — whole filesystem r/w** |
| **worse_query** | forcequitOS + 0xjohnny | 26.0–26.7.2 | other apps' containers (Data/Application, App Group, PluginKit, InternalDaemon) |
| **worse_query** | forcequitOS + 0xjohnny | 27.0–27.2 | full `/var/mobile` tree + system containers |
| **bad_query** (C) | forcequitOS | 26.0–26.6.1, 27.0b4 | Containers/Data/Application, InternalDaemon, PluginKitPlugin, Shared/AppGroup (+ `/var/containers/Data/System`, Shared/SystemGroup on 27) |
| **CVE-2026-28995** | Tony Gorez, Vamshi Paili | < 26.5 | app containers, **read-only** (App Intents `../` traversal) |
| **MobileHouseArrest** | 0xjohnny | 26.0–26.6.1, 27.0b4 | **all container classes** (2,4,7,10,12,13,15) — widens whatever method is active |
| cache_redirect | pwnsh research | — | research only; inert (never selected) |

### Which method runs on which build

| iOS build | Primary | Fallback | Effective reach |
|---|---|---|---|
| **≤ 18.x** | **jailbreak** | — | **root / whole filesystem** |
| **26.0 – 26.0.1** | **jailbreak** | worse_query | **root / whole filesystem** |
| 26.0.2 – 26.4.x | worse_query | CVE-2026-28995 (read-only) | other apps' containers |
| 26.5 – 26.6.1 | worse_query | bad_query | other apps' containers |
| 26.6.2 – 26.7.2 | worse_query | — | other apps' containers |
| 27.0 – 27.0.1 | worse_query | bad_query (27.0b4) | full `/var/mobile` + system containers |
| 27.1 – 27.2 | worse_query | — | full `/var/mobile` + system containers |
| **≥ 27.3** | — | — | **unsupported screen, no shell** |

If the app is signed with the `com.apple.mobile.MobileHouseArrest` identity
(detected at runtime from the Mach-O code signature), every method's reach is
widened to **all container classes**. MHA needs **TrollStore or a paid developer
certificate** — free sideloading (AltStore/SideStore) fails with error
9400/9401 and MHA simply stays off.

### Where that lands on disk, by access level

- **root (jailbreak)** → `/`, `/var`, `/private`, `/System` (read), everything
  the kernel lets root touch.
- **full /var/mobile + system (worse_query on 27)** → `/var/mobile/…` and
  `/var/containers/Data/System`, Shared/SystemGroup.
- **app containers (worse_query/bad_query on 26, CVE read-only)** →
  `/var/mobile/Containers/Data/Application/*`, `Shared/AppGroup/*`,
  `Data/PluginKitPlugin/*`, `Data/InternalDaemon/*`.
- **all containers (MHA)** → the above plus the remaining managed container
  classes.
- **unsupported** → nothing; the shell never launches.

---

## Current functional state (important for testing)

The exploit cores are **not bridged in yet** — the method files are stubs with
`// INTEGRATION POINT` markers. So right now, on a supported build:

- The terminal **still launches** (so you can test the whole shell and UI).
- `activate()` throws "not bridged in", so pwnsh falls back to a bare
  `PosixFileHandle` and prints a red banner line saying reach is limited.
- In that state it can read whatever the app process **already** can: its own
  sandbox container and world-readable system paths. Protected paths return
  "Operation not permitted" — which is the honest result without the extension.
- Once you drop the upstream code into the marked integration points
  (`WorseQueryMethod.activate()`, `bad_query.c`, `JailbreakMethod.activate()`,
  …), `activate()` returns a handle and the reach in the tables above becomes
  real — no other code changes needed.

On **≥ 27.3** you get the unsupported screen regardless, by design.

---

## Terminal modes

Settings → Terminal Mode switches between:

- **Normal** (default) — a regular sandboxed terminal. No access-method logic
  runs at all: `JailedMethod` returns the plain `PosixFileHandle`, `~` points at
  the app's own container, and the status bar reads `normal` / `normal`.
- **Elevated** — the original access-method flow described above. The method
  stubs and their version table are unchanged.

Switching modes reloads the session. The mode is the first line of the banner.

### Network commands (normal mode)

- `ping [-c count] [-i seconds] host` — ICMP echo via an ICMP datagram socket,
  with per-packet RTT and summary statistics.
- `ssh [-p port] [user@]host [command ...]` — Citadel SSH client (pinned to
  0.11.1, which supports the iOS 16 target). Password auth.
  - Type `ssh pi@100.x.y.z` and you get a Linux-style hidden prompt
    (`pi@100.x.y.z's password: `) followed by a spinner while it connects. No
    `export SSH_PASSWORD` needed; that variable is only an optional shortcut.
  - Without a command it opens a live PTY: the prompt switches to
    `pi@100.x.y.z %`, each typed line goes to the remote shell, and
    `exit` / `logout` / `~.` returns to the local terminal. Tailscale IPs work
    like any other hostname or address.
  - With a command (`ssh pi@100.x.y.z uptime`) it runs once and returns.

### Fun / utility commands

- `log [-n N] [path|session|--clear]` — tails a readable log file. With no path
  it tries the usual `/var/log` locations, then falls back to pwnsh's own
  in-memory activity log (iOS sandboxing blocks system logs on stock devices).
- `fastfetch` / `neofetch` — Apple-style info card with a coloured logo: OS,
  device, uptime, CPU, memory, battery, disk, locale, command count and the
  device's IPv4 interfaces (Tailscale `utun` addresses included).

---

## Commands

`cd pwd ls (-l -a -h -R -F -1) tree` ·
`cat cp (-r) mv mkdir (-p) rm (-r -f) touch ln (-s)` ·
`find (-name -type -size) grep (-r -i -l -n)` ·
`stat file du (-s -h) hexdump xxd strings` ·
`plist (read/get/set/del) entitlements containers gestalt` ·
`ping ssh` ·
`log ([-n N] [path|session|--clear]) fastfetch neofetch` ·
`echo wc sort uniq head tail diff base64` ·
`clear history alias unalias env export whoami uname (-a) help (methods)`

Plus pipes `|`, redirects `>` `>>`, `$VAR` / `${VAR}`, `;`, persisted aliases &
history, up/down recall and tab completion.

- `containers` enumerates installed apps by bundle ID via KAMUI-style parsing of
  each container's metadata plist (works around `MCMEnumerate…` returning empty
  on iOS 26).
- `entitlements` reads the entitlements blob straight out of a binary's Mach-O
  code signature.
- `gestalt` reads MobileGestalt keys via `libMobileGestalt` loaded at runtime.
- `uname -a` prints device model, iOS version + build, active method and access
  level.

---

## Build

```sh
cd ~/Projects/pwnsh
xcodegen generate      # regenerates pwnsh.xcodeproj from project.yml
open pwnsh.xcodeproj    # build & run in Xcode (needs full Xcode, not just CLT)
```

- Deployment target **iOS 16.0** (so it also installs on the ≤18 builds the
  jailbreak path targets); the 26/27 methods gate themselves at runtime.
- Bundle ID `com.pwnsh.terminal`; App Group `group.com.pwnsh.terminal`
  entitlement is the redirection target worse_query/bad_query need when
  sideloaded.
- C bridging header is wired for `bad_query.c`.
- Citadel (`0.11.1`) and `swift-nio` are Swift packages; the first build fetches
  them.
- iPhone + iPad.
