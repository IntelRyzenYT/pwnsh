import Foundation

enum FileCommands {

    static let all: [Command] = [
        ShellCommand(name: "cat", summary: "print file contents", handler: cat),
        ShellCommand(name: "cp", summary: "copy files and directories (-r)", handler: cp),
        ShellCommand(name: "mv", summary: "move or rename files", handler: mv),
        ShellCommand(name: "mkdir", summary: "create directories (-p)", handler: mkdir),
        ShellCommand(name: "rm", summary: "remove files and directories (-r -f)", handler: rm),
        ShellCommand(name: "touch", summary: "create an empty file", handler: touch),
        ShellCommand(name: "ln", summary: "create links (-s for symlink)", handler: ln)
    ]

    static func cat(_ ctx: CommandContext) -> CommandResult {
        let (_, positionals) = ctx.partition()
        if positionals.isEmpty {
            return .ok(ctx.stdin)
        }
        var out = ""
        var stderr = ""
        var exit: Int32 = 0
        for arg in positionals {
            let path = ctx.resolve(arg)
            do {
                let data = try ctx.handle.readFile(at: path)
                if let text = String(data: data, encoding: .utf8) {
                    out += text
                } else {
                    out += String(decoding: data, as: UTF8.self)
                }
            } catch {
                stderr += "cat: \(error.localizedDescription)\n"; exit = 1
            }
        }
        return CommandResult(stdout: out, stderr: stderr, exitCode: exit)
    }

    static func cp(_ ctx: CommandContext) -> CommandResult {
        let (flags, positionals) = ctx.partition()
        let opts = Set(flags.flatMap { $0.dropFirst() })
        let recursive = opts.contains("r") || opts.contains("R")

        guard positionals.count >= 2 else {
            return .error("cp: usage: cp [-r] source... dest")
        }
        let sources = positionals.dropLast().map { ctx.resolve($0) }
        let destArg = positionals.last!
        let dest = ctx.resolve(destArg)
        let destIsDir = ctx.handle.isDirectory(at: dest)

        if sources.count > 1 && !destIsDir {
            return .error("cp: target \(destArg) is not a directory")
        }

        var stderr = ""
        var exit: Int32 = 0
        for src in sources {
            guard ctx.handle.fileExists(at: src) else {
                stderr += "cp: \(src): No such file or directory\n"; exit = 1; continue
            }
            if ctx.handle.isDirectory(at: src) && !recursive {
                stderr += "cp: \(src): is a directory (use -r)\n"; exit = 1; continue
            }
            let finalDest = destIsDir
                ? (dest as NSString).appendingPathComponent(PathUtil.basename(src))
                : dest
            do { try ctx.handle.copyItem(from: src, to: finalDest) }
            catch { stderr += "cp: \(error.localizedDescription)\n"; exit = 1 }
        }
        return CommandResult(stderr: stderr, exitCode: exit)
    }

    static func mv(_ ctx: CommandContext) -> CommandResult {
        let (_, positionals) = ctx.partition()
        guard positionals.count >= 2 else {
            return .error("mv: usage: mv source... dest")
        }
        let sources = positionals.dropLast().map { ctx.resolve($0) }
        let destArg = positionals.last!
        let dest = ctx.resolve(destArg)
        let destIsDir = ctx.handle.isDirectory(at: dest)

        if sources.count > 1 && !destIsDir {
            return .error("mv: target \(destArg) is not a directory")
        }

        var stderr = ""
        var exit: Int32 = 0
        for src in sources {
            guard ctx.handle.fileExists(at: src) else {
                stderr += "mv: \(src): No such file or directory\n"; exit = 1; continue
            }
            let finalDest = destIsDir
                ? (dest as NSString).appendingPathComponent(PathUtil.basename(src))
                : dest
            do { try ctx.handle.moveItem(from: src, to: finalDest) }
            catch { stderr += "mv: \(error.localizedDescription)\n"; exit = 1 }
        }
        return CommandResult(stderr: stderr, exitCode: exit)
    }

    static func mkdir(_ ctx: CommandContext) -> CommandResult {
        let (flags, positionals) = ctx.partition()
        let parents = Set(flags.flatMap { $0.dropFirst() }).contains("p")
        guard !positionals.isEmpty else { return .error("mkdir: missing operand") }

        var stderr = ""
        var exit: Int32 = 0
        for arg in positionals {
            let path = ctx.resolve(arg)
            if parents {
                if createWithParents(path, ctx: ctx, stderr: &stderr) { } else { exit = 1 }
            } else {
                if ctx.handle.fileExists(at: path) {
                    stderr += "mkdir: \(arg): File exists\n"; exit = 1; continue
                }
                do { try ctx.handle.createDirectory(at: path) }
                catch { stderr += "mkdir: \(error.localizedDescription)\n"; exit = 1 }
            }
        }
        return CommandResult(stderr: stderr, exitCode: exit)
    }

    private static func createWithParents(_ path: String, ctx: CommandContext,
                                          stderr: inout String) -> Bool {
        if ctx.handle.fileExists(at: path) { return ctx.handle.isDirectory(at: path) }
        let parent = PathUtil.dirname(path)
        if parent != "/" && !parent.isEmpty && !ctx.handle.fileExists(at: parent) {
            if !createWithParents(parent, ctx: ctx, stderr: &stderr) { return false }
        }
        do { try ctx.handle.createDirectory(at: path); return true }
        catch { stderr += "mkdir: \(error.localizedDescription)\n"; return false }
    }

    static func rm(_ ctx: CommandContext) -> CommandResult {
        let (flags, positionals) = ctx.partition()
        let opts = Set(flags.flatMap { $0.dropFirst() })
        let recursive = opts.contains("r") || opts.contains("R")
        let force = opts.contains("f")

        guard !positionals.isEmpty else {
            return force ? .ok() : .error("rm: missing operand")
        }
        var stderr = ""
        var exit: Int32 = 0
        for arg in positionals {
            let path = ctx.resolve(arg)
            guard ctx.handle.fileExists(at: path) else {
                if !force { stderr += "rm: \(arg): No such file or directory\n"; exit = 1 }
                continue
            }
            if ctx.handle.isDirectory(at: path) && !recursive {
                stderr += "rm: \(arg): is a directory (use -r)\n"; exit = 1; continue
            }
            do { try ctx.handle.removeItem(at: path) }
            catch {
                if !force { stderr += "rm: \(error.localizedDescription)\n"; exit = 1 }
            }
        }
        return CommandResult(stderr: stderr, exitCode: exit)
    }

    static func touch(_ ctx: CommandContext) -> CommandResult {
        let (_, positionals) = ctx.partition()
        guard !positionals.isEmpty else { return .error("touch: missing file operand") }
        var stderr = ""
        var exit: Int32 = 0
        for arg in positionals {
            let path = ctx.resolve(arg)
            if ctx.handle.fileExists(at: path) {
                if let data = try? ctx.handle.readFile(at: path) {
                    try? ctx.handle.writeFile(at: path, data: data)
                }
                continue
            }
            do { try ctx.handle.writeFile(at: path, data: Data()) }
            catch { stderr += "touch: \(error.localizedDescription)\n"; exit = 1 }
        }
        return CommandResult(stderr: stderr, exitCode: exit)
    }

    static func ln(_ ctx: CommandContext) -> CommandResult {
        let (flags, positionals) = ctx.partition()
        let symbolic = Set(flags.flatMap { $0.dropFirst() }).contains("s")
        guard positionals.count >= 2 else {
            return .error("ln: usage: ln [-s] target link_name")
        }
        let target = positionals[0]
        let linkPath = ctx.resolve(positionals[1])

        do {
            if symbolic {
                try ctx.handle.createSymlink(at: linkPath, pointingTo: target)
            } else {
                try ctx.handle.copyItem(from: ctx.resolve(target), to: linkPath)
            }
        } catch {
            return .error("ln: \(error.localizedDescription)")
        }
        return .ok()
    }
}
