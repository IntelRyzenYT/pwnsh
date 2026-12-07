import Foundation

enum FSObserveCommands {

    static let all: [Command] = [
        ShellCommand(name: "fs-snapshot", summary: "record file metadata under a tag for later comparison", handler: fsSnapshot),
        ShellCommand(name: "fs-diff", summary: "compare current state against a snapshot", handler: fsDiff),
        ShellCommand(name: "crash-logs", summary: "list and display crash reports", handler: crashLogs),
        ShellCommand(name: "syslog", summary: "read recent system log entries", handler: syslog)
    ]

    private static func snapshotsDirectory() -> String {
        let paths = NSSearchPathForDirectoriesInDomains(.documentDirectory, .userDomainMask, true)
        let docs = paths.first ?? "/var/mobile/Documents"
        return (docs as NSString).appendingPathComponent("snapshots")
    }

    static func fsSnapshot(_ ctx: CommandContext) -> CommandResult {
        let (flags, positionals) = ctx.partition()

        if flags.contains("--list") || flags.contains("-l") {
            return listSnapshots()
        }

        let tag = positionals.first ?? "default"
        let root = positionals.count > 1 ? ctx.resolve(positionals[1]) : ctx.cwd

        guard ctx.handle.isDirectory(at: root) else {
            return .error("fs-snapshot: \(root): not a directory")
        }

        var entries: [[String: Any]] = []
        walkForSnapshot(root: root, path: root, ctx: ctx, entries: &entries, depth: 0, maxDepth: 10)

        let snapshot: [String: Any] = [
            "tag": tag,
            "root": root,
            "timestamp": ISO8601DateFormatter().string(from: Date()),
            "entries": entries
        ]

        do {
            let jsonData = try JSONSerialization.data(withJSONObject: snapshot, options: [.sortedKeys])
            let dir = snapshotsDirectory()
            let fm = FileManager.default
            if !fm.fileExists(atPath: dir) {
                try fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
            }
            let path = (dir as NSString).appendingPathComponent("\(tag).json")
            try jsonData.write(to: URL(fileURLWithPath: path))
            return .ok("snapshot '\(tag)': \(entries.count) entries recorded from \(root)\n")
        } catch {
            return .error("fs-snapshot: \(error.localizedDescription)")
        }
    }

    private static func walkForSnapshot(root: String, path: String, ctx: CommandContext,
                                        entries: inout [[String: Any]], depth: Int, maxDepth: Int) {
        guard depth <= maxDepth else { return }
        guard let items = try? ctx.handle.contentsOfDirectory(at: path) else { return }

        for item in items {
            var entry: [String: Any] = [
                "path": item.path,
                "type": "\(item.type)",
                "size": item.size
            ]
            if let mod = item.modificationDate {
                entry["modified"] = ISO8601DateFormatter().string(from: mod)
            }
            entries.append(entry)

            if item.isDirectory {
                walkForSnapshot(root: root, path: item.path, ctx: ctx,
                                entries: &entries, depth: depth + 1, maxDepth: maxDepth)
            }
        }
    }

    private static func listSnapshots() -> CommandResult {
        let dir = snapshotsDirectory()
        let fm = FileManager.default
        guard fm.fileExists(atPath: dir),
              let files = try? fm.contentsOfDirectory(atPath: dir) else {
            return .ok("no snapshots saved\n")
        }
        let jsons = files.filter { $0.hasSuffix(".json") }.sorted()
        if jsons.isEmpty { return .ok("no snapshots saved\n") }
        var out = ""
        for f in jsons {
            let tag = f.replacingOccurrences(of: ".json", with: "")
            let path = (dir as NSString).appendingPathComponent(f)
            if let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                let ts = (json["timestamp"] as? String) ?? "?"
                let count = (json["entries"] as? [[String: Any]])?.count ?? 0
                let root = (json["root"] as? String) ?? "?"
                out += "\(tag)  \(count) entries  \(root)  \(ts)\n"
            } else {
                out += "\(tag)\n"
            }
        }
        return .ok(out)
    }

    static func fsDiff(_ ctx: CommandContext) -> CommandResult {
        let (_, positionals) = ctx.partition()
        guard let tag = positionals.first else {
            return .error("fs-diff: usage: fs-diff <tag>")
        }

        let path = (snapshotsDirectory() as NSString).appendingPathComponent("\(tag).json")
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let entries = json["entries"] as? [[String: Any]],
              let root = json["root"] as? String else {
            return .error("fs-diff: snapshot '\(tag)' not found (run fs-snapshot \(tag) first)")
        }

        var oldByPath: [String: [String: Any]] = [:]
        for entry in entries {
            if let p = entry["path"] as? String {
                oldByPath[p] = entry
            }
        }

        var currentPaths: Set<String> = []
        var currentEntries: [[String: Any]] = []
        var walkEntries: [[String: Any]] = []
        walkForSnapshot(root: root, path: root, ctx: ctx, entries: &walkEntries, depth: 0, maxDepth: 10)
        for entry in walkEntries {
            if let p = entry["path"] as? String {
                currentPaths.insert(p)
                currentEntries.append(entry)
            }
        }

        var created: [String] = []
        var modified: [String] = []
        var deleted: [String] = []

        for entry in currentEntries {
            guard let p = entry["path"] as? String else { continue }
            if let old = oldByPath[p] {
                let oldMod = old["modified"] as? String
                let newMod = entry["modified"] as? String
                let oldSize = old["size"] as? Int64
                let newSize = entry["size"] as? Int64
                if oldMod != newMod || oldSize != newSize {
                    modified.append(p)
                }
            } else {
                created.append(p)
            }
        }

        for entry in entries {
            if let p = entry["path"] as? String, !currentPaths.contains(p) {
                deleted.append(p)
            }
        }

        if created.isEmpty && modified.isEmpty && deleted.isEmpty {
            return .ok("no changes since snapshot '\(tag)'\n")
        }

        var out = "diff against snapshot '\(tag)':\n\n"

        if !created.isEmpty {
            let label = ctx.colorize ? ANSI.color(ANSI.green, "created") : "created"
            out += "\(label) (\(created.count))\n"
            for p in created.sorted() {
                let rel = p.hasPrefix(root) ? String(p.dropFirst(root.count + (root.hasSuffix("/") ? 0 : 1))) : p
                out += "  + \(rel)\n"
            }
        }

        if !modified.isEmpty {
            let label = ctx.colorize ? ANSI.color(ANSI.yellow, "modified") : "modified"
            out += "\(label) (\(modified.count))\n"
            for p in modified.sorted() {
                let rel = p.hasPrefix(root) ? String(p.dropFirst(root.count + (root.hasSuffix("/") ? 0 : 1))) : p
                out += "  ~ \(rel)\n"
            }
        }

        if !deleted.isEmpty {
            let label = ctx.colorize ? ANSI.color(ANSI.red, "deleted") : "deleted"
            out += "\(label) (\(deleted.count))\n"
            for p in deleted.sorted() {
                let rel = p.hasPrefix(root) ? String(p.dropFirst(root.count + (root.hasSuffix("/") ? 0 : 1))) : p
                out += "  - \(rel)\n"
            }
        }

        out += "\n\(created.count) created, \(modified.count) modified, \(deleted.count) deleted\n"
        return .ok(out)
    }

    static func crashLogs(_ ctx: CommandContext) -> CommandResult {
        let (flags, positionals) = ctx.partition()
        let filter = positionals.first
        let showContent = flags.contains("-v") || flags.contains("--verbose")

        let crashDirs = [
            "/var/mobile/Library/Logs/CrashReporter",
            "/var/logs/CrashReporter",
            "/Library/Logs/CrashReporter",
            "/var/mobile/Library/Logs/CrashReporter/DiagnosticLogs"
        ]

        var out = ""
        var total = 0

        for dir in crashDirs {
            guard ctx.handle.isDirectory(at: dir) else { continue }
            guard let items = try? ctx.handle.contentsOfDirectory(at: dir) else { continue }
            var crashes = items.filter {
                $0.name.hasSuffix(".ips") || $0.name.hasSuffix(".crash") ||
                $0.name.hasSuffix(".log") || $0.name.hasSuffix(".synced")
            }
            if let f = filter {
                crashes = crashes.filter { $0.name.localizedCaseInsensitiveContains(f) }
            }
            crashes.sort {
                ($0.modificationDate ?? .distantPast) > ($1.modificationDate ?? .distantPast)
            }
            guard !crashes.isEmpty else { continue }

            let header = ctx.colorize ? ANSI.color(ANSI.bold + ANSI.cyan, dir) : dir
            out += "\(header)\n"

            for crash in crashes.prefix(50) {
                let date = crash.modificationDate.map { Formatters.lsDate($0) } ?? "?"
                let size = Formatters.humanSize(crash.size)
                out += "  \(Formatters.pad(crash.name, 50)) \(date)  \(size)\n"
                total += 1

                if showContent {
                    if let data = try? ctx.handle.readFile(at: crash.path),
                       let text = String(data: data, encoding: .utf8) {
                        let lines = text.components(separatedBy: "\n")
                        let preview = lines.prefix(30).joined(separator: "\n")
                        out += "\(preview)\n"
                        if lines.count > 30 { out += "  ... (\(lines.count - 30) more lines)\n" }
                        out += "\n"
                    }
                }
            }
        }

        if total == 0 {
            return .ok("no crash logs found (needs filesystem access to /var/mobile/Library/Logs)\n")
        }
        out += "\n\(total) report\(total == 1 ? "" : "s")\n"
        return .ok(out)
    }

    static func syslog(_ ctx: CommandContext) -> CommandResult {
        let (flags, positionals) = ctx.partition()
        let filter = positionals.first
        var lineCount = 50
        for f in flags {
            if f.hasPrefix("-n"), let n = Int(f.dropFirst(2)) { lineCount = n }
        }

        let logPaths = [
            "/var/log/syslog",
            "/var/log/system.log",
            "/var/mobile/Library/Logs/MobileInstallation/MobileInstallation.log.0",
            "/var/log/asl"
        ]

        for logPath in logPaths {
            if ctx.handle.fileExists(at: logPath) && !ctx.handle.isDirectory(at: logPath) {
                do {
                    let data = try ctx.handle.readFile(at: logPath)
                    guard let text = String(data: data, encoding: .utf8) else { continue }
                    var lines = text.components(separatedBy: "\n")
                    if let f = filter {
                        lines = lines.filter { $0.localizedCaseInsensitiveContains(f) }
                    }
                    let tail = Array(lines.suffix(lineCount))
                    if tail.isEmpty { continue }
                    var out = ""
                    if ctx.colorize {
                        out += ANSI.color(ANSI.dim, "--- \(logPath) ---") + "\n"
                    } else {
                        out += "--- \(logPath) ---\n"
                    }
                    out += tail.joined(separator: "\n")
                    if !out.hasSuffix("\n") { out += "\n" }
                    return .ok(out)
                } catch {
                    continue
                }
            }
        }

        // try asl directory as fallback
        let aslDir = "/var/log/asl"
        if ctx.handle.isDirectory(at: aslDir) {
            if let items = try? ctx.handle.contentsOfDirectory(at: aslDir) {
                let logs = items.filter { $0.name.hasSuffix(".asl") }
                    .sorted { ($0.modificationDate ?? .distantPast) > ($1.modificationDate ?? .distantPast) }
                if !logs.isEmpty {
                    var out = "ASL log files in \(aslDir):\n"
                    for log in logs.prefix(20) {
                        let date = log.modificationDate.map { Formatters.lsDate($0) } ?? "?"
                        out += "  \(log.name)  \(date)  \(Formatters.humanSize(log.size))\n"
                    }
                    return .ok(out)
                }
            }
        }

        return .error("syslog: no readable log files found (needs filesystem access to /var/log)")
    }
}
