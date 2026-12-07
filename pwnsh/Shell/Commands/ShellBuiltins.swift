import Foundation

enum ShellBuiltins {

    static let all: [Command] = [
        ShellCommand(name: "echo", summary: "print arguments (-n -e)", handler: echo),
        ShellCommand(name: "wc", summary: "count lines, words, bytes (-l -w -c)", handler: wc),
        ShellCommand(name: "sort", summary: "sort lines (-r -n -u -f)", handler: sort),
        ShellCommand(name: "uniq", summary: "filter adjacent duplicate lines (-c -d)", handler: uniq),
        ShellCommand(name: "head", summary: "print the first lines (-n)", handler: head),
        ShellCommand(name: "tail", summary: "print the last lines (-n)", handler: tail),
        ShellCommand(name: "diff", summary: "compare two files line by line", handler: diff),
        ShellCommand(name: "base64", summary: "base64 encode or decode (-d)", handler: base64)
    ]

    static func echo(_ ctx: CommandContext) -> CommandResult {
        var noNewline = false
        var interpret = false
        var words = ctx.operands
        while let first = words.first, first == "-n" || first == "-e" || first == "-ne" || first == "-en" {
            if first.contains("n") { noNewline = true }
            if first.contains("e") { interpret = true }
            words.removeFirst()
        }
        var text = words.joined(separator: " ")
        if interpret {
            text = text
                .replacingOccurrences(of: "\\n", with: "\n")
                .replacingOccurrences(of: "\\t", with: "\t")
                .replacingOccurrences(of: "\\\\", with: "\\")
        }
        return .ok(text + (noNewline ? "" : "\n"))
    }

    static func wc(_ ctx: CommandContext) -> CommandResult {
        let (flags, positionals) = ctx.partition()
        let opts = Set(flags.flatMap { $0.dropFirst() })
        let wantLines = opts.contains("l")
        let wantWords = opts.contains("w")
        let wantBytes = opts.contains("c")
        let all = !wantLines && !wantWords && !wantBytes

        func counts(_ text: String) -> (l: Int, w: Int, c: Int) {
            let lines = text.isEmpty ? 0 : text.filter { $0 == "\n" }.count
                + (text.hasSuffix("\n") ? 0 : (text.isEmpty ? 0 : 1))
            let words = text.split { $0 == " " || $0 == "\n" || $0 == "\t" }.count
            let bytes = text.utf8.count
            return (lines, words, bytes)
        }

        func format(_ c: (l: Int, w: Int, c: Int), label: String?) -> String {
            var parts: [String] = []
            if all || wantLines { parts.append(Formatters.lpad("\(c.l)", 7)) }
            if all || wantWords { parts.append(Formatters.lpad("\(c.w)", 7)) }
            if all || wantBytes { parts.append(Formatters.lpad("\(c.c)", 7)) }
            var line = parts.joined(separator: " ")
            if let label { line += " \(label)" }
            return line + "\n"
        }

        if positionals.isEmpty {
            return .ok(format(counts(ctx.stdin), label: nil))
        }

        var out = ""
        var stderr = ""
        var exit: Int32 = 0
        var totals = (l: 0, w: 0, c: 0)
        for arg in positionals {
            guard let data = try? ctx.handle.readFile(at: ctx.resolve(arg)),
                  let text = String(data: data, encoding: .utf8) else {
                stderr += "wc: \(arg): No such file or directory\n"; exit = 1; continue
            }
            let c = counts(text)
            totals = (totals.l + c.l, totals.w + c.w, totals.c + c.c)
            out += format(c, label: arg)
        }
        if positionals.count > 1 { out += format(totals, label: "total") }
        return CommandResult(stdout: out, stderr: stderr, exitCode: exit)
    }

    static func sort(_ ctx: CommandContext) -> CommandResult {
        let (flags, positionals) = ctx.partition()
        let opts = Set(flags.flatMap { $0.dropFirst() })
        let reverse = opts.contains("r")
        let numeric = opts.contains("n")
        let unique = opts.contains("u")
        let fold = opts.contains("f")

        let (text, err) = textInput(ctx, positionals)
        if let err { return .error("sort: \(err)") }
        var lines = splitLines(text)

        lines.sort { a, b in
            if numeric {
                let na = Double(a.trimmingCharacters(in: .whitespaces)) ?? 0
                let nb = Double(b.trimmingCharacters(in: .whitespaces)) ?? 0
                return na < nb
            }
            let x = fold ? a.lowercased() : a
            let y = fold ? b.lowercased() : b
            return x < y
        }
        if reverse { lines.reverse() }
        if unique {
            var seen = Set<String>()
            lines = lines.filter { seen.insert($0).inserted }
        }
        return .ok(lines.isEmpty ? "" : lines.joined(separator: "\n") + "\n")
    }

    static func uniq(_ ctx: CommandContext) -> CommandResult {
        let (flags, positionals) = ctx.partition()
        let opts = Set(flags.flatMap { $0.dropFirst() })
        let count = opts.contains("c")
        let dupesOnly = opts.contains("d")

        let (text, err) = textInput(ctx, positionals)
        if let err { return .error("uniq: \(err)") }
        let lines = splitLines(text)

        var out = ""
        var i = 0
        while i < lines.count {
            var run = 1
            while i + run < lines.count && lines[i + run] == lines[i] { run += 1 }
            if !dupesOnly || run > 1 {
                if count {
                    out += "\(Formatters.lpad("\(run)", 4)) \(lines[i])\n"
                } else {
                    out += lines[i] + "\n"
                }
            }
            i += run
        }
        return .ok(out)
    }

    static func head(_ ctx: CommandContext) -> CommandResult {
        lineSlice(ctx, name: "head", fromEnd: false)
    }

    static func tail(_ ctx: CommandContext) -> CommandResult {
        lineSlice(ctx, name: "tail", fromEnd: true)
    }

    private static func lineSlice(_ ctx: CommandContext, name: String, fromEnd: Bool) -> CommandResult {
        var n = 10
        var files: [String] = []
        let args = ctx.operands
        var i = 0
        while i < args.count {
            if args[i] == "-n", i + 1 < args.count, let v = Int(args[i + 1]) {
                n = v; i += 2; continue
            }
            if args[i].hasPrefix("-n"), let v = Int(args[i].dropFirst(2)) {
                n = v; i += 1; continue
            }
            if args[i].hasPrefix("-"), let v = Int(args[i].dropFirst()) {
                n = v; i += 1; continue
            }
            files.append(args[i]); i += 1
        }

        let (text, err) = textInput(ctx, files)
        if let err { return .error("\(name): \(err)") }
        let lines = splitLines(text)
        let slice = fromEnd ? Array(lines.suffix(n)) : Array(lines.prefix(n))
        return .ok(slice.isEmpty ? "" : slice.joined(separator: "\n") + "\n")
    }

    // lcs-based normal diff
    static func diff(_ ctx: CommandContext) -> CommandResult {
        let (_, positionals) = ctx.partition()
        guard positionals.count == 2 else {
            return .error("diff: usage: diff file1 file2")
        }
        guard let d1 = try? ctx.handle.readFile(at: ctx.resolve(positionals[0])),
              let t1 = String(data: d1, encoding: .utf8) else {
            return .error("diff: \(positionals[0]): No such file or directory")
        }
        guard let d2 = try? ctx.handle.readFile(at: ctx.resolve(positionals[1])),
              let t2 = String(data: d2, encoding: .utf8) else {
            return .error("diff: \(positionals[1]): No such file or directory")
        }
        let a = splitLines(t1)
        let b = splitLines(t2)
        let out = unifiedDiff(a, b)
        return out.isEmpty ? .ok() : CommandResult(stdout: out, exitCode: 1)
    }

    private static func unifiedDiff(_ a: [String], _ b: [String]) -> String {
        let n = a.count, m = b.count
        var lcs = Array(repeating: Array(repeating: 0, count: m + 1), count: n + 1)
        if n > 0 && m > 0 {
            for i in stride(from: n - 1, through: 0, by: -1) {
                for j in stride(from: m - 1, through: 0, by: -1) {
                    lcs[i][j] = a[i] == b[j] ? lcs[i + 1][j + 1] + 1
                        : max(lcs[i + 1][j], lcs[i][j + 1])
                }
            }
        }
        var out = ""
        var i = 0, j = 0
        var dels: [String] = []
        var adds: [String] = []
        var delStart = 1, addStart = 1

        func flush() {
            guard !dels.isEmpty || !adds.isEmpty else { return }
            let delEnd = delStart + dels.count - 1
            let addEnd = addStart + adds.count - 1
            if !dels.isEmpty && !adds.isEmpty {
                out += "\(range(delStart, delEnd))c\(range(addStart, addEnd))\n"
                for d in dels { out += "< \(d)\n" }
                out += "---\n"
                for ad in adds { out += "> \(ad)\n" }
            } else if !dels.isEmpty {
                out += "\(range(delStart, delEnd))d\(addStart - 1)\n"
                for d in dels { out += "< \(d)\n" }
            } else {
                out += "\(delStart - 1)a\(range(addStart, addEnd))\n"
                for ad in adds { out += "> \(ad)\n" }
            }
            dels = []; adds = []
        }

        while i < n && j < m {
            if a[i] == b[j] {
                flush()
                i += 1; j += 1
                delStart = i + 1; addStart = j + 1
            } else if lcs[i + 1][j] >= lcs[i][j + 1] {
                if dels.isEmpty && adds.isEmpty { delStart = i + 1; addStart = j + 1 }
                dels.append(a[i]); i += 1
            } else {
                if dels.isEmpty && adds.isEmpty { delStart = i + 1; addStart = j + 1 }
                adds.append(b[j]); j += 1
            }
        }
        if dels.isEmpty && adds.isEmpty { delStart = i + 1; addStart = j + 1 }
        while i < n { dels.append(a[i]); i += 1 }
        while j < m { adds.append(b[j]); j += 1 }
        flush()
        return out
    }

    private static func range(_ lo: Int, _ hi: Int) -> String {
        lo == hi ? "\(lo)" : "\(lo),\(hi)"
    }

    static func base64(_ ctx: CommandContext) -> CommandResult {
        let (flags, positionals) = ctx.partition()
        let decode = Set(flags.flatMap { $0.dropFirst() }).contains("d")

        let rawData: Data
        if let first = positionals.first {
            guard let d = try? ctx.handle.readFile(at: ctx.resolve(first)) else {
                return .error("base64: \(first): No such file or directory")
            }
            rawData = d
        } else {
            rawData = Data(ctx.stdin.utf8)
        }

        if decode {
            let cleaned = String(decoding: rawData, as: UTF8.self)
                .components(separatedBy: .whitespacesAndNewlines).joined()
            guard let decoded = Data(base64Encoded: cleaned) else {
                return .error("base64: invalid input")
            }
            return .ok(String(decoding: decoded, as: UTF8.self))
        } else {
            let encoded = rawData.base64EncodedString()
            return .ok(encoded + "\n")
        }
    }

    private static func textInput(_ ctx: CommandContext, _ files: [String]) -> (String, String?) {
        if files.isEmpty { return (ctx.stdin, nil) }
        var combined = ""
        for f in files {
            guard let data = try? ctx.handle.readFile(at: ctx.resolve(f)),
                  let text = String(data: data, encoding: .utf8) else {
                return ("", "\(f): No such file or directory")
            }
            combined += text
        }
        return (combined, nil)
    }

    private static func splitLines(_ text: String) -> [String] {
        var t = text
        if t.hasSuffix("\n") { t.removeLast() }
        if t.isEmpty { return [] }
        return t.components(separatedBy: "\n")
    }
}
