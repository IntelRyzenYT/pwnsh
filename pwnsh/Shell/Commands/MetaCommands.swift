import Foundation

enum MetaCommands {

    static let clearSentinel = "\u{000C}"

    static let all: [Command] = [
        ShellCommand(name: "clear", summary: "clear the terminal screen", handler: clear),
        ShellCommand(name: "history", summary: "show command history (-c to clear)", handler: history),
        ShellCommand(name: "alias", summary: "define or list aliases", handler: alias),
        ShellCommand(name: "unalias", summary: "remove an alias", handler: unalias),
        ShellCommand(name: "env", summary: "list environment variables", handler: env),
        ShellCommand(name: "export", summary: "set an environment variable", handler: export),
        ShellCommand(name: "whoami", summary: "print the current user", handler: whoami),
        ShellCommand(name: "uname", summary: "print system / access info (-a)", handler: uname),
        ShellCommand(name: "help", summary: "list commands (help methods for access info)", handler: help)
    ]

    static func clear(_ ctx: CommandContext) -> CommandResult {
        .ok(clearSentinel)
    }

    static func history(_ ctx: CommandContext) -> CommandResult {
        if ctx.operands.first == "-c" {
            ctx.env.clearHistory()
            return .ok()
        }
        var out = ""
        for (i, line) in ctx.env.history.enumerated() {
            out += "\(Formatters.lpad("\(i + 1)", 5))  \(line)\n"
        }
        return .ok(out)
    }

    static func alias(_ ctx: CommandContext) -> CommandResult {
        let operands = ctx.operands
        if operands.isEmpty {
            let names = ctx.env.aliases.keys.sorted()
            var out = ""
            for name in names {
                out += "alias \(name)='\(ctx.env.aliases[name]!)'\n"
            }
            return .ok(out)
        }

        var out = ""
        for operand in operands {
            if let eq = operand.firstIndex(of: "=") {
                let name = String(operand[..<eq])
                let value = String(operand[operand.index(after: eq)...])
                ctx.env.setAlias(name, value)
            } else if let value = ctx.env.aliases[operand] {
                out += "alias \(operand)='\(value)'\n"
            } else {
                out += "alias: \(operand): not found\n"
            }
        }
        return .ok(out)
    }

    static func unalias(_ ctx: CommandContext) -> CommandResult {
        guard let name = ctx.operands.first else {
            return .error("unalias: usage: unalias name")
        }
        ctx.env.removeAlias(name)
        return .ok()
    }

    static func env(_ ctx: CommandContext) -> CommandResult {
        var out = ""
        var vars = ctx.env.vars
        vars["PWD"] = ctx.cwd
        for key in vars.keys.sorted() {
            out += "\(key)=\(vars[key]!)\n"
        }
        return .ok(out)
    }

    static func export(_ ctx: CommandContext) -> CommandResult {
        let operands = ctx.operands
        if operands.isEmpty { return env(ctx) }
        for operand in operands {
            if let eq = operand.firstIndex(of: "=") {
                let name = String(operand[..<eq])
                let value = String(operand[operand.index(after: eq)...])
                ctx.env.set(name, value)
            }
        }
        return .ok()
    }

    static func whoami(_ ctx: CommandContext) -> CommandResult {
        .ok((ctx.env.get("USER") ?? "mobile") + "\n")
    }

    static func uname(_ ctx: CommandContext) -> CommandResult {
        let s = ctx.session
        let opts = Set(ctx.operands.flatMap { $0.dropFirst() })
        let verbose = opts.contains("a")

        if !verbose && !ctx.operands.isEmpty {
            if opts.contains("s") || opts.contains("o") { return .ok("Darwin\n") }
            if opts.contains("m") { return .ok(s.deviceModel + "\n") }
            if opts.contains("r") { return .ok(s.iosVersion.description + "\n") }
        }

        if !verbose {
            return .ok("Darwin\n")
        }

        var out = ""
        out += "Device:  \(s.deviceModel)\n"
        out += "System:  iOS \(s.iosVersion.detailedDescription)\n"
        out += "Kernel:  Darwin \(IOSVersion.systemBuildIdentifier() ?? "?")\n"
        out += "Method:  \(s.methodName) (\(s.methodCredit))\n"
        out += "Access:  \(s.accessLevel.description)\n"
        return .ok(out)
    }

    static func help(_ ctx: CommandContext) -> CommandResult {
        if ctx.operands.first == "methods" {
            return helpMethods(ctx)
        }

        var out = "pwnsh - commands:\n\n"
        let commands = ctx.session.engine.ordered
        let width = commands.map { $0.name.count }.max() ?? 8
        for command in commands {
            let name = ctx.colorize ? ANSI.color(ANSI.green, Formatters.pad(command.name, width))
                                    : Formatters.pad(command.name, width)
            out += "  \(name)  \(command.summary)\n"
        }
        out += "\nPipes |, redirects > >>, variables $VAR, aliases and ; are supported.\n"
        out += "Run `help methods` for the active access method.\n"
        return .ok(out)
    }

    private static func helpMethods(_ ctx: CommandContext) -> CommandResult {
        var out = "access methods:\n\n"
        for method in MethodRegistry.shared.methods {
            let versions = method.supportedVersions.isEmpty ? "-"
                : method.supportedVersions.map { "\($0.lowerBound)-\($0.upperBound)" }.joined(separator: ", ")
            let name = ctx.colorize ? ANSI.color(ANSI.bold + ANSI.cyan, method.name) : method.name
            out += "  \(name)\n"
            out += "    credit:  \(method.credit)\n"
            out += "    iOS:     \(versions)\n"
            out += "    access:  \(method.accessLevel.description)\n"
            if !method.sourceURL.isEmpty { out += "    source:  \(method.sourceURL)\n" }
            out += "    \(method.mechanism)\n\n"
        }
        out += "active: \(ctx.session.methodName) - \(ctx.session.accessLevel.description)\n"
        return .ok(out)
    }
}
