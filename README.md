<p align="center">
  <img src="pwnsh/Assets.xcassets/AppIcon.appiconset/icon-1024.png" width="128" height="128" style="border-radius: 22%;" alt="pwnsh">
</p>

<h1 align="center">pwnsh</h1>
<p align="center">A jailed iOS terminal with elevated permissions and certain filesystem access</p>

---

pwnsh is a terminal emulator for iOS that uses published sandbox escape techniques to give you filesystem access outside the app container, all without a jailbreak on supported builds of iOS.
50+ commands, ssh, theming, and a security research toolbox for inspecting apps, binaries, and system services on-device

### How it works

pwnsh integrates published open-source exploits that trick iOS into granting sandbox extensions for paths outside the app container, once consumed, normal file operations just work against those paths

| method | type | iOS range | status |
|--------|------|-----------|--------|
| worse_query | symlink redirect via containermanagerd | 26.0 - 27.2 | working |
| bad_query | path traversal via containermanagerd | 26.0 - 26.6.1 | working |
| jailbreak | detects existing jailbreak for root | ≤18, 26.0-26.0.1 | working |
| App Intents traversal | read-only path traversal (CVE-2026-28995) | 26.0 - 26.4 | coming soon |
| MobileHouseArrest | signing identity trick | 26.0 - 27.0 | coming soon |
| cache_redirect | research direction | tbd | coming soon |

### Features

- tabbed terminal with inline prompt and hardware keyboard support
- worse_query and bad_query sandbox escapes for accessing certain system locations and app containers
- jailbreak detection for full filesystem access on jailbroken devices
- ssh client built in (password auth, interactive PTY)
- fastfetch / neofetch system info
- Mach-O binary parser and entitlements viewer
- sandbox profile reader, xpc service lister, framework browser
- filesystem snapshots and diffs
- crash log viewer
- 5 color themes (classic green, amber crt, mono, ocean, paper)
- alternate app icons
- full ansi color support including 256-color and truecolor

### Building

you need xcode and [xcodegen](https://github.com/yonaskolb/XcodeGen)

first, clone this repo then run:

```
cd pwnsh
xcodegen generate
open pwnsh.xcodeproj
```

Build for a real device (simulator doesnt have the sandbox behavior these exploits need) and sideload with altstore or sidestore)

### download

[download here](https://github.com/alolaxd/pwnsh/releases/tag/v1.0.0)

### credits

- [forcequitOS](https://github.com/forcequitOS) + 0xjohnny for worse_query
- [forcequitOS](https://github.com/forcequitOS) for bad_query
- Tony Gorez + Vamshi Paili for CVE-2026-28995 research

  Contributions and suggestions welcome :)

### license

The pwnsh shell and UI code is provided as-is for educational and security research purposes

worse_query and pathleak are licensed under GPL-3.0 by Taj C (forcequitOS)
bad_query is by Taj C (forcequitOS)
