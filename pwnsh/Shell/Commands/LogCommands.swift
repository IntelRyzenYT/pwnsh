import Foundation

enum LogCommands {

    static let all: [Command] = [
        ShellCommand(name: "log",
                     summary: "show logs (log [-n N] [path|session|--clear])",
                     handler: log)
    ]

    private static let systemCandidates = [
        "/var/log/system.log",
        "/private/var/log/system.log",
        "/var/log/syslog",
        "/var/log/oslog.log",
        "/private/var/log/oslog.log"
    ]

    static func log(_ ctx: CommandContext) -> CommandResult {
        let args = ctx.operands
        var limit = 40
        var path: String?
        var clear = false
        var i = 0

        while i < args.count {
            switch args[i] {
            case "-n":
                guard i + 1 < args.count, let n = Int(args[i + 1]), n > 0 else {
                    return .error("log: -n needs a positive count")
                }
                limit = n; i += 2
            case "--clear":
                clear = true; i += 1
            case "session":
                path = ""; i += 1
            default:
                path = ctx.resolve(args[i]); i += 1
            }
        }

        if clear {
            CommandLog.shared.clear()
            return .ok("activity log cleared\n")
        }

        if let explicit = path {
            if explicit.isEmpty { return sessionLog(limit: limit, ctx: ctx) }
            return readFile(explicit, limit: limit, ctx: ctx)
        }

        // try system log paths
        for candidate in systemCandidates {
            guard ctx.handle.isReadable(path: candidate),
                  let data = try? ctx.handle.readFile(at: candidate),
                  let text = String(data: data, encoding: .utf8),
                  !text.isEmpty else { continue }
            return tail(text, limit: limit, title: candidate, ctx: ctx)
        }

        return sessionLog(limit: limit, ctx: ctx)
    }

    private static func readFile(_ path: String, limit: Int,
                                 ctx: CommandContext) -> CommandResult {
        guard ctx.handle.fileExists(at: path) else {
            return .error("log: \(path): no such file")
        }
        guard let data = try? ctx.handle.readFile(at: path),
              let text = String(data: data, encoding: .utf8) else {
            return .error("log: \(path): unreadable")
        }
        return tail(text, limit: limit, title: path, ctx: ctx)
    }

    private static func tail(_ text: String, limit: Int, title: String,
                             ctx: CommandContext) -> CommandResult {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        let selected = Array(lines.suffix(limit))
        var out = ""
        if ctx.colorize {
            out += ANSI.color(ANSI.bold + ANSI.cyan, "--- \(title) (last \(selected.count)) ---") + "\n"
        } else {
            out += "--- \(title) (last \(selected.count)) ---\n"
        }
        out += selected.joined(separator: "\n")
        if !out.hasSuffix("\n") { out += "\n" }
        return .ok(out)
    }

    private static func sessionLog(limit: Int, ctx: CommandContext) -> CommandResult {
        let entries = Array(CommandLog.shared.snapshot().suffix(limit))
        var out = ""
        if ctx.colorize {
            out += ANSI.color(ANSI.bold + ANSI.cyan, "--- pwnsh activity (last \(entries.count)) ---") + "\n"
        } else {
            out += "--- pwnsh activity (last \(entries.count)) ---\n"
        }
        if entries.isEmpty {
            out += "no commands recorded yet\n"
            return .ok(out)
        }

        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        for entry in entries {
            let time = formatter.string(from: entry.date)
            let status = entry.exitCode == 0 ? "ok" : "exit \(entry.exitCode)"
            out += "\(time)  \(Formatters.pad(entry.line, 42))  \(status)  \(entry.outputLines) lines\n"
        }
        let note = "system logs are not readable from this sandbox - " +
                   "use `log <path>` for a log file you can access"
        out += ctx.colorize ? ANSI.color(ANSI.gray, note) : note
        out += "\n"
        return .ok(out)
    }
}
