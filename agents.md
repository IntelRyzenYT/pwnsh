# What is pwnsh?

**pwnsh** is an iOS terminal emulator and security research toolkit that provides filesystem access beyond the standard iOS app sandbox. It achieves this by integrating published, open-source sandbox escape techniques — specifically `worse_query` and `bad_query` by forcequitOS — which exploit path resolution behaviors in Apple's `containermanagerd` service to obtain read-write sandbox extensions for paths outside the app's container.

## Architecture

pwnsh is built as a native SwiftUI application with a layered architecture:

### Access Layer (`pwnsh/Access/`)
The access layer abstracts filesystem operations behind a `FileHandle` protocol. Multiple "access methods" implement different sandbox escape techniques, each returning a `FileHandle` on success. The `MethodRegistry` automatically selects the best available method for the running iOS version and falls through to fallbacks if the primary method fails.

Currently integrated methods:
- **worse_query** — Uses App Group symlink redirection to trick `containermanagerd` into issuing `com.apple.app-sandbox.read-write` sandbox extensions. Primary method for iOS 26.0–27.2.
- **bad_query** — C-based path traversal (`../../../..`) through `containermanagerd`'s query interface. Fallback for iOS 26.0–27.0.
- **jailbreak** — Detects an existing jailbreak by probing root-only paths. For iOS ≤18 and early iOS 26 builds.

### Shell Engine (`pwnsh/Shell/`)
A complete command interpreter with:
- Pipeline execution (pipes, redirects, variable expansion)
- Alias system with recursive expansion
- 50+ built-in commands across navigation, file operations, search, inspection, networking, and iOS-specific tooling
- Tab completion and command history
- Quote-aware argument parsing

### Terminal UI (`pwnsh/Terminal/`)
A SwiftUI-based terminal interface featuring:
- Tabbed sessions with independent state
- Inline prompt rendering (not a separate text field)
- Full ANSI SGR escape sequence rendering including 256-color and 24-bit truecolor
- Hardware keyboard support (arrow keys, tab completion)
- Five color themes with a palette system

### Security Research Toolbox (`pwnsh/Shell/Commands/Toolbox/`)
Specialized commands for on-device security research:
- **Recon**: sandbox profile viewer, service/daemon lister, XPC service enumeration, framework browser
- **App Inspection**: bundle info viewer with entitlements, URL schemes, and container paths; file pull for export
- **Binary Inspection**: self-contained Mach-O parser (fat/thin binaries, load commands, linked dylibs, code signing, entitlements extraction); dyld shared cache image listing
- **Filesystem Observation**: JSON-based filesystem snapshots with diffing, crash log viewer, system log reader

### Bridge (`pwnsh/Bridge/`)
Contains the upstream C/Objective-C exploit implementations (worse_query, bad_query, pathleak) connected to Swift through a bridging header. These files are unmodified copies of the upstream source.

## How the Sandbox Escape Works

1. The app has an App Group entitlement (`group.com.pwnsh.terminal`)
2. `worse_query` creates a symlink inside the App Group's `Library/Caches` directory pointing at the target path (e.g., `/var/mobile`)
3. It queries `containermanagerd` to resolve the App Group container path, which follows the symlink and resolves to the target
4. `containermanagerd` mints a `com.apple.app-sandbox.read-write` sandbox extension token for the resolved path
5. The app consumes the token via `sandbox_extension_consume()`
6. After consumption, standard POSIX file operations (`open`, `readdir`, `stat`, etc.) succeed against the target path
7. The symlink is cleaned up and `Library/Caches` is restored

`bad_query` achieves the same result through path traversal in the query's part domain field rather than symlink redirection.

## Technical Requirements

- iOS 16.0+ deployment target (for jailbreak path compatibility)
- `com.apple.security.application-groups` entitlement with a valid App Group
- Ad-hoc or developer signing (AltStore, SideStore, or Xcode)
- Real device only — the iOS Simulator lacks `containermanagerd` and real sandbox behavior
