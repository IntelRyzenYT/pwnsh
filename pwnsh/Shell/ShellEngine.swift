import Foundation

struct CommandResult {
    var stdout: String
    var stderr: String
    var exitCode: Int32

    init(stdout: String = "", stderr: String = "", exitCode: Int32 = 0) {
        self.stdout = stdout
        self.stderr = stderr
        self.exitCode = exitCode
    }

    static func ok(_ s: String = "") -> CommandResult { .init(stdout: s) }
    static func error(_ s: String, code: Int32 = 1) -> CommandResult {
        .init(stderr: s, exitCode: code)
    }
}

final class CommandContext {
    let args: [String]
    let stdin: String
    let colorize: Bool
    unowned let session: ShellHost

    init(args: [String], stdin: String, colorize: Bool, session: ShellHost) {
        self.args = args
        self.stdin = stdin
        self.colorize = colorize
        self.session = session
    }

    var env: ShellEnvironment { session.environment }
    var handle: FileHandle { session.handle }
    var cwd: String { session.cwd }

    var operands: [String] { Array(args.dropFirst()) }

    func partition() -> (flags: [String], positionals: [String]) {
        var flags: [String] = []
        var positionals: [String] = []
        var afterDoubleDash = false
        for arg in operands {
            if afterDoubleDash { positionals.append(arg); continue }
            if arg == "--" { afterDoubleDash = true; continue }
            if arg.hasPrefix("-") && arg.count > 1 { flags.append(arg) }
            else { positionals.append(arg) }
        }
        return (flags, positionals)
    }

    func resolve(_ path: String) -> String {
        PathUtil.resolve(path, cwd: cwd, home: env.get("HOME") ?? "/var/mobile")
    }
}

protocol Command {
    var name: String { get }
    var summary: String { get }
    func run(_ ctx: CommandContext) -> CommandResult
}

struct ShellCommand: Command {
    let name: String
    let summary: String
    let handler: (CommandContext) -> CommandResult
    func run(_ ctx: CommandContext) -> CommandResult { handler(ctx) }
}

final class ShellEngine {

    unowned let session: ShellHost
    private(set) var registry: [String: Command] = [:]
    private(set) var ordered: [Command] = []

    init(session: ShellHost) {
        self.session = session
        register(NavigationCommands.all)
        register(FileCommands.all)
        register(SearchCommands.all)
        register(InspectCommands.all)
        register(IOSCommands.all)
        register(ReconCommands.all)
        register(NetworkCommands.all)
        register(LogCommands.all)
        register(FastFetchCommands.all)
        register(AppInspectCommands.all)
        register(FSObserveCommands.all)
        register(BinaryInspectCommands.all)
        register(ShellBuiltins.all)
        register(MetaCommands.all)
    }

    private func register(_ commands: [Command]) {
        for c in commands {
            registry[c.name] = c
            ordered.append(c)
        }
    }

    func execute(_ line: String) -> String {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return "" }
        session.environment.appendHistory(trimmed)

        let pipelines: [ParsedPipeline]
        do {
            pipelines = try CommandParser.parse(trimmed) { [weak self] name in
                self?.expandVariable(name) ?? ""
            }
        } catch {
            return (error.localizedDescription) + "\n"
        }

        var output = ""
        for pipeline in pipelines {
            output += PipelineExecutor(engine: self).run(pipeline)
        }
        return output
    }

    func command(named name: String) -> Command? { registry[name] }

    func expandVariable(_ name: String) -> String {
        if name == "PWD" { return session.cwd }
        if name == "?" { return "\(session.lastExitCode)" }
        return session.environment.get(name) ?? ""
    }

    func applyAliases(_ cmd: ParsedCommand, seen: Set<String> = []) -> ParsedCommand {
        guard let first = cmd.args.first,
              let expansion = session.environment.aliases[first],
              !seen.contains(first) else { return cmd }
        let words = PathUtil.splitWords(expansion)
        guard !words.isEmpty else { return cmd }
        let newArgs = words + Array(cmd.args.dropFirst())
        let next = ParsedCommand(args: newArgs, redirects: cmd.redirects)
        return applyAliases(next, seen: seen.union([first]))
    }
}

enum PathUtil {

    static func resolve(_ path: String, cwd: String, home: String) -> String {
        var p = path
        if p.isEmpty { return cwd }
        if p == "~" { p = home }
        else if p.hasPrefix("~/") { p = home + String(p.dropFirst(1)) }

        let full = p.hasPrefix("/") ? p : (cwd == "/" ? "/" + p : cwd + "/" + p)
        return normalize(full)
    }

    static func normalize(_ path: String) -> String {
        let isAbsolute = path.hasPrefix("/")
        var stack: [String] = []
        for part in path.split(separator: "/", omittingEmptySubsequences: true) {
            switch part {
            case ".":  continue
            case "..":
                if !stack.isEmpty && stack.last != ".." { stack.removeLast() }
                else if !isAbsolute { stack.append("..") }
            default:
                stack.append(String(part))
            }
        }
        let joined = stack.joined(separator: "/")
        return isAbsolute ? "/" + joined : (joined.isEmpty ? "." : joined)
    }

    static func splitWords(_ s: String) -> [String] {
        var words: [String] = []
        var current = ""
        var inSingle = false
        var inDouble = false
        var has = false
        for c in s {
            if c == "'" && !inDouble { inSingle.toggle(); has = true }
            else if c == "\"" && !inSingle { inDouble.toggle(); has = true }
            else if (c == " " || c == "\t") && !inSingle && !inDouble {
                if has { words.append(current); current = ""; has = false }
            } else { current.append(c); has = true }
        }
        if has { words.append(current) }
        return words
    }

    static func basename(_ path: String) -> String {
        (path as NSString).lastPathComponent
    }

    static func dirname(_ path: String) -> String {
        (path as NSString).deletingLastPathComponent
    }
}
