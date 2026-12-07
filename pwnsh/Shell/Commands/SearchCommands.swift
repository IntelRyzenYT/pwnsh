import Foundation

enum SearchCommands {

    static let all: [Command] = [
        ShellCommand(name: "find", summary: "find files (-name -type -size)", handler: find),
        ShellCommand(name: "grep", summary: "search text (-r -i -l -n)", handler: grep)
    ]

    static func find(_ ctx: CommandContext) -> CommandResult {
        var startPaths: [String] = []
        var namePattern: String?
        var typeFilter: Character?
        var sizeFilter: (op: Character, bytes: Int64)?

        var i = 0
        let args = ctx.operands
        while i < args.count {
            let arg = args[i]
            switch arg {
            case "-name":
                i += 1; namePattern = i < args.count ? args[i] : nil
            case "-type":
                i += 1; typeFilter = i < args.count ? args[i].first : nil
            case "-size":
                i += 1
                if i < args.count { sizeFilter = parseSize(args[i]) }
            default:
                if !arg.hasPrefix("-") { startPaths.append(ctx.resolve(arg)) }
            }
            i += 1
        }
        if startPaths.isEmpty { startPaths = [ctx.cwd] }

        var out = ""
        var stderr = ""
        var exit: Int32 = 0
        for start in startPaths {
            guard ctx.handle.fileExists(at: start) else {
                stderr += "find: \(start): No such file or directory\n"; exit = 1; continue
            }
            findWalk(start, ctx: ctx, namePattern: namePattern,
                     typeFilter: typeFilter, sizeFilter: sizeFilter, out: &out)
        }
        return CommandResult(stdout: out, stderr: stderr, exitCode: exit)
    }

    private static func findWalk(_ path: String, ctx: CommandContext,
                                 namePattern: String?, typeFilter: Character?,
                                 sizeFilter: (op: Character, bytes: Int64)?,
                                 out: inout String) {
        guard let attr = try? ctx.handle.fileAttributes(at: path) else { return }

        if matches(path: path, attr: attr, namePattern: namePattern,
                   typeFilter: typeFilter, sizeFilter: sizeFilter) {
            out += path + "\n"
        }

        if attr.type == .directory {
            if let items = try? ctx.handle.contentsOfDirectory(at: path) {
                for item in items {
                    findWalk(item.path, ctx: ctx, namePattern: namePattern,
                             typeFilter: typeFilter, sizeFilter: sizeFilter, out: &out)
                }
            }
        }
    }

    private static func matches(path: String, attr: FileAttributes,
                                namePattern: String?, typeFilter: Character?,
                                sizeFilter: (op: Character, bytes: Int64)?) -> Bool {
        if let pattern = namePattern {
            if !glob(pattern, matches: PathUtil.basename(path)) { return false }
        }
        if let t = typeFilter {
            let actual: Character
            switch attr.type {
            case .directory: actual = "d"
            case .symlink:   actual = "l"
            case .socket:    actual = "s"
            case .fifo:      actual = "p"
            case .blockDevice: actual = "b"
            case .characterDevice: actual = "c"
            default:         actual = "f"
            }
            if actual != t { return false }
        }
        if let (op, bytes) = sizeFilter {
            switch op {
            case "+": if !(attr.size > bytes) { return false }
            case "-": if !(attr.size < bytes) { return false }
            default:  if attr.size != bytes { return false }
            }
        }
        return true
    }

    private static func parseSize(_ s: String) -> (op: Character, bytes: Int64)? {
        var str = s
        var op: Character = "="
        if let first = str.first, first == "+" || first == "-" {
            op = first; str.removeFirst()
        }
        var multiplier: Int64 = 1
        if let last = str.last, "kKmMgGcC".contains(last) {
            switch last {
            case "k", "K": multiplier = 1024
            case "m", "M": multiplier = 1024 * 1024
            case "g", "G": multiplier = 1024 * 1024 * 1024
            default: multiplier = 1
            }
            str.removeLast()
        }
        guard let value = Int64(str) else { return nil }
        return (op, value * multiplier)
    }

    static func grep(_ ctx: CommandContext) -> CommandResult {
        let opts = parseGrepFlags(ctx)
        guard let pattern = opts.pattern else {
            return .error("grep: usage: grep [-r -i -l -n] pattern [file...]")
        }

        let regex = compile(pattern, ignoreCase: opts.ignoreCase)
        var out = ""
        var stderr = ""
        var exit: Int32 = 1

        func search(text: String, label: String?) {
            let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
            var fileHadMatch = false
            for (idx, line) in lines.enumerated() {
                let str = String(line)
                guard lineMatches(str, regex: regex, pattern: pattern,
                                  ignoreCase: opts.ignoreCase) else { continue }
                exit = 0
                fileHadMatch = true
                if opts.filesOnly { break }
                var prefix = ""
                if let label, opts.showName { prefix += "\(label):" }
                if opts.lineNumbers { prefix += "\(idx + 1):" }
                out += prefix + str + "\n"
            }
            if opts.filesOnly && fileHadMatch, let label { out += label + "\n" }
        }

        if opts.files.isEmpty {
            search(text: ctx.stdin, label: nil)
        } else {
            for file in opts.files {
                let path = ctx.resolve(file)
                if ctx.handle.isDirectory(at: path) {
                    if opts.recursive {
                        grepTree(path, ctx: ctx, opts: opts, regex: regex,
                                 pattern: pattern, out: &out, exit: &exit)
                    } else {
                        stderr += "grep: \(file): Is a directory\n"
                    }
                    continue
                }
                guard let data = try? ctx.handle.readFile(at: path),
                      let text = String(data: data, encoding: .utf8) else {
                    stderr += "grep: \(file): No such file or directory\n"; continue
                }
                search(text: text, label: path)
            }
        }
        return CommandResult(stdout: out, stderr: stderr, exitCode: exit)
    }

    private struct GrepOptions {
        var recursive = false
        var ignoreCase = false
        var filesOnly = false
        var lineNumbers = false
        var showName = false
        var pattern: String?
        var files: [String] = []
    }

    private static func parseGrepFlags(_ ctx: CommandContext) -> GrepOptions {
        var o = GrepOptions()
        var rest: [String] = []
        for arg in ctx.operands {
            if arg.hasPrefix("-") && arg.count > 1 && o.pattern == nil {
                for ch in arg.dropFirst() {
                    switch ch {
                    case "r", "R": o.recursive = true
                    case "i": o.ignoreCase = true
                    case "l": o.filesOnly = true
                    case "n": o.lineNumbers = true
                    default: break
                    }
                }
            } else { rest.append(arg) }
        }
        if let first = rest.first { o.pattern = first; o.files = Array(rest.dropFirst()) }
        o.showName = o.recursive || o.files.count > 1
        return o
    }

    // walk directory tree for recursive grep
    private static func grepTree(_ dir: String, ctx: CommandContext, opts: GrepOptions,
                                 regex: NSRegularExpression?, pattern: String,
                                 out: inout String, exit: inout Int32) {
        guard let items = try? ctx.handle.contentsOfDirectory(at: dir) else { return }
        for item in items {
            if item.isDirectory && !item.isSymlink {
                grepTree(item.path, ctx: ctx, opts: opts, regex: regex,
                         pattern: pattern, out: &out, exit: &exit)
            } else if item.type == .regular || item.type == .executable {
                guard let data = try? ctx.handle.readFile(at: item.path),
                      let text = String(data: data, encoding: .utf8) else { continue }
                let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
                var matched = false
                for (idx, line) in lines.enumerated() {
                    let str = String(line)
                    guard lineMatches(str, regex: regex, pattern: pattern,
                                      ignoreCase: opts.ignoreCase) else { continue }
                    exit = 0; matched = true
                    if opts.filesOnly { break }
                    var prefix = "\(item.path):"
                    if opts.lineNumbers { prefix += "\(idx + 1):" }
                    out += prefix + str + "\n"
                }
                if opts.filesOnly && matched { out += item.path + "\n" }
            }
        }
    }

    private static func compile(_ pattern: String, ignoreCase: Bool) -> NSRegularExpression? {
        let options: NSRegularExpression.Options = ignoreCase ? [.caseInsensitive] : []
        return try? NSRegularExpression(pattern: pattern, options: options)
    }

    private static func lineMatches(_ line: String, regex: NSRegularExpression?,
                                    pattern: String, ignoreCase: Bool) -> Bool {
        if let regex {
            let range = NSRange(line.startIndex..<line.endIndex, in: line)
            return regex.firstMatch(in: line, options: [], range: range) != nil
        }
        return ignoreCase
            ? line.lowercased().contains(pattern.lowercased())
            : line.contains(pattern)
    }

    // shell glob matching with * ? and [...]
    static func glob(_ pattern: String, matches name: String) -> Bool {
        let p = Array(pattern)
        let s = Array(name)
        return globMatch(p, 0, s, 0)
    }

    private static func globMatch(_ p: [Character], _ pi: Int,
                                  _ s: [Character], _ si: Int) -> Bool {
        var pi = pi, si = si
        while pi < p.count {
            let pc = p[pi]
            if pc == "*" {
                while pi < p.count && p[pi] == "*" { pi += 1 }
                if pi == p.count { return true }
                var k = si
                while k <= s.count {
                    if globMatch(p, pi, s, k) { return true }
                    k += 1
                }
                return false
            } else if pc == "?" {
                if si >= s.count { return false }
                pi += 1; si += 1
            } else if pc == "[" {
                guard si < s.count else { return false }
                var j = pi + 1
                var negate = false
                if j < p.count && (p[j] == "!" || p[j] == "^") { negate = true; j += 1 }
                var matched = false
                while j < p.count && p[j] != "]" {
                    if j + 2 < p.count && p[j + 1] == "-" && p[j + 2] != "]" {
                        if s[si] >= p[j] && s[si] <= p[j + 2] { matched = true }
                        j += 3
                    } else {
                        if s[si] == p[j] { matched = true }
                        j += 1
                    }
                }
                if j < p.count { j += 1 }
                if matched == negate { return false }
                pi = j; si += 1
            } else {
                if si >= s.count || s[si] != pc { return false }
                pi += 1; si += 1
            }
        }
        return si == s.count
    }
}
