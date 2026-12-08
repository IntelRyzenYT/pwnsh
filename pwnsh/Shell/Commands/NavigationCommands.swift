import Foundation

enum NavigationCommands {

    static let all: [Command] = [
        ShellCommand(name: "cd", summary: "change the current directory", handler: cd),
        ShellCommand(name: "pwd", summary: "print the current directory", handler: pwd),
        ShellCommand(name: "ls", summary: "list directory contents (-l -a -h -R -F -1)", handler: ls),
        ShellCommand(name: "tree", summary: "recursively list directories as a tree", handler: tree)
    ]

    static func cd(_ ctx: CommandContext) -> CommandResult {
        let (_, positionals) = ctx.partition()
        let target = positionals.first.map { ctx.resolve($0) }
            ?? (ctx.env.get("HOME") ?? "/")

        guard ctx.handle.fileExists(at: target) else {
            return .error("cd: \(positionals.first ?? target): No such file or directory")
        }
        guard ctx.handle.isDirectory(at: target) else {
            return .error("cd: \(positionals.first ?? target): Not a directory")
        }
        guard ctx.handle.isReadable(path: target) else {
            return .error("cd: \(positionals.first ?? target): Permission denied")
        }
        ctx.session.cwd = target
        ctx.env.set("PWD", target)
        return .ok()
    }

    static func pwd(_ ctx: CommandContext) -> CommandResult {
        .ok(ctx.cwd + "\n")
    }

    static func ls(_ ctx: CommandContext) -> CommandResult {
        let (flags, positionals) = ctx.partition()
        let opts = Set(flags.flatMap { $0.dropFirst() })
        let long = opts.contains("l")
        let showAll = opts.contains("a")
        let human = opts.contains("h")
        let recursive = opts.contains("R")
        let classify = opts.contains("F")
        let onePerLine = opts.contains("1")

        let targets = positionals.isEmpty ? [ctx.cwd] : positionals.map { ctx.resolve($0) }
        var out = ""
        var stderr = ""
        var exit: Int32 = 0

        var fileItems: [FileItem] = []
        var dirs: [String] = []
        for t in targets {
            guard ctx.handle.fileExists(at: t) else {
                stderr += "ls: \(t): No such file or directory\n"; exit = 1; continue
            }
            if ctx.handle.isDirectory(at: t) { dirs.append(t) }
            else if let attr = try? ctx.handle.fileAttributes(at: t) {
                fileItems.append(FileItem(name: t, path: t, type: attr.type,
                                          size: attr.size, modificationDate: attr.modificationDate,
                                          posixPermissions: attr.posixPermissions,
                                          symlinkDestination: attr.symlinkDestination))
            }
        }

        if !fileItems.isEmpty {
            out += renderListing(fileItems, long: long, human: human,
                                 classify: classify, onePerLine: onePerLine, ctx: ctx,
                                 parentDir: "")
        }

        let multiple = (dirs.count + (fileItems.isEmpty ? 0 : 1)) > 1
        var firstBlock = fileItems.isEmpty
        for dir in dirs {
            out += listDirectory(dir, ctx: ctx, long: long, showAll: showAll,
                                 human: human, classify: classify, onePerLine: onePerLine,
                                 recursive: recursive, header: multiple || recursive,
                                 firstBlock: &firstBlock, stderr: &stderr, exit: &exit)
        }

        return CommandResult(stdout: out, stderr: stderr, exitCode: exit)
    }

    private static func listDirectory(_ dir: String, ctx: CommandContext,
                                      long: Bool, showAll: Bool, human: Bool,
                                      classify: Bool, onePerLine: Bool, recursive: Bool,
                                      header: Bool, firstBlock: inout Bool,
                                      stderr: inout String, exit: inout Int32) -> String {
        var out = ""
        let items: [FileItem]
        do { items = try ctx.handle.contentsOfDirectory(at: dir) }
        catch {
            stderr += "ls: \(error.localizedDescription)\n"; exit = 1; return out
        }

        if header {
            if !firstBlock { out += "\n" }
            out += "\(dir):\n"
        }
        firstBlock = false

        let visible = showAll ? items : items.filter { !$0.isHidden }
        out += renderListing(visible, long: long, human: human,
                             classify: classify, onePerLine: onePerLine, ctx: ctx,
                             parentDir: dir)

        if recursive {
            for item in visible where item.isDirectory && !item.isSymlink {
                out += listDirectory(item.path, ctx: ctx, long: long, showAll: showAll,
                                     human: human, classify: classify, onePerLine: onePerLine,
                                     recursive: true, header: true,
                                     firstBlock: &firstBlock, stderr: &stderr, exit: &exit)
            }
        }
        return out
    }

    private static let containerRoots: Set<String> = [
        "/var/mobile/Containers/Data/Application",
        "/var/mobile/Containers/Shared/AppGroup",
        "/var/mobile/Containers/Data/PluginKitPlugin",
        "/var/mobile/Containers/Data/InternalDaemon",
        "/var/containers/Data/System",
        "/var/containers/Shared/SystemGroup"
    ]

    private static func containerLabel(for item: FileItem, parentDir: String,
                                       ctx: CommandContext) -> String? {
        guard item.isDirectory, containerRoots.contains(parentDir) else { return nil }
        let metaPath = (item.path as NSString).appendingPathComponent(
            ".com.apple.mobile_container_manager.metadata.plist")
        guard ctx.handle.fileExists(at: metaPath),
              let data = try? ctx.handle.readFile(at: metaPath),
              let plist = try? PropertyListSerialization.propertyList(
                  from: data, format: nil) as? [String: Any] else { return nil }
        let bundleID = (plist["MCMMetadataIdentifier"] as? String) ?? (plist["identifier"] as? String)
        let displayName = (plist["MCMMetadataDisplayName"] as? String) ?? (plist["displayName"] as? String)
        guard let bid = bundleID else { return nil }
        if let dn = displayName { return "\(bid) (\(dn))" }
        return bid
    }

    private static func renderListing(_ items: [FileItem], long: Bool, human: Bool,
                                      classify: Bool, onePerLine: Bool,
                                      ctx: CommandContext, parentDir: String = "") -> String {
        guard !items.isEmpty else { return "" }

        if long {
            let sizeStrings = items.map { item -> String in
                human ? Formatters.humanSize(item.size) : "\(item.size)"
            }
            let sizeWidth = sizeStrings.map(\.count).max() ?? 1
            var lines: [String] = []
            for (item, sizeStr) in zip(items, sizeStrings) {
                let perms = Formatters.permissionString(type: item.type, mode: item.posixPermissions)
                let date = Formatters.lsDate(item.modificationDate)
                var name = ctx.colorize ? ANSI.colorize(item.name, type: item.type) : item.name
                if let label = containerLabel(for: item, parentDir: parentDir, ctx: ctx) {
                    let arrow = ctx.colorize ? ANSI.color(ANSI.gray, " → ") : " → "
                    let labelStr = ctx.colorize ? ANSI.color(ANSI.cyan, label) : label
                    name += arrow + labelStr
                } else if item.isSymlink, let dest = item.symlinkDestination {
                    name += " -> \(dest)"
                } else if classify {
                    name += item.type.indicator
                }
                lines.append("\(perms)  \(Formatters.lpad(sizeStr, sizeWidth)) \(date) \(name)")
            }
            return lines.joined(separator: "\n") + "\n"
        }

        let names = items.map { item -> String in
            var n = ctx.colorize ? ANSI.colorize(item.name, type: item.type) : item.name
            if let label = containerLabel(for: item, parentDir: parentDir, ctx: ctx) {
                let arrow = ctx.colorize ? ANSI.color(ANSI.gray, " → ") : " → "
                let labelStr = ctx.colorize ? ANSI.color(ANSI.cyan, label) : label
                n += arrow + labelStr
            } else if classify {
                n += item.type.indicator
            }
            return n
        }
        if onePerLine {
            return names.joined(separator: "\n") + "\n"
        }
        return names.joined(separator: "  ") + "\n"
    }

    // recursive tree view
    static func tree(_ ctx: CommandContext) -> CommandResult {
        let (flags, positionals) = ctx.partition()
        let opts = Set(flags.flatMap { $0.dropFirst() })
        let showAll = opts.contains("a")
        let root = positionals.first.map { ctx.resolve($0) } ?? ctx.cwd

        guard ctx.handle.fileExists(at: root) else {
            return .error("tree: \(root): No such file or directory")
        }
        var out = (ctx.colorize ? ANSI.colorize(root, type: .directory) : root) + "\n"
        var dirCount = 0
        var fileCount = 0
        walk(root, prefix: "", ctx: ctx, showAll: showAll,
             out: &out, dirs: &dirCount, files: &fileCount)
        out += "\n\(dirCount) director\(dirCount == 1 ? "y" : "ies"), "
        out += "\(fileCount) file\(fileCount == 1 ? "" : "s")\n"
        return .ok(out)
    }

    private static func walk(_ dir: String, prefix: String, ctx: CommandContext,
                             showAll: Bool, out: inout String,
                             dirs: inout Int, files: inout Int) {
        guard let items = try? ctx.handle.contentsOfDirectory(at: dir) else { return }
        let visible = showAll ? items : items.filter { !$0.isHidden }
        for (index, item) in visible.enumerated() {
            let isLastEntry = index == visible.count - 1
            let branch = isLastEntry ? "└── " : "├── "
            let name = ctx.colorize ? ANSI.colorize(item.name, type: item.type) : item.name
            out += prefix + branch + name + "\n"
            if item.isDirectory { dirs += 1 } else { files += 1 }
            if item.isDirectory && !item.isSymlink {
                let extend = isLastEntry ? "    " : "│   "
                walk(item.path, prefix: prefix + extend, ctx: ctx,
                     showAll: showAll, out: &out, dirs: &dirs, files: &files)
            }
        }
    }
}
