import Foundation

enum ParseError: LocalizedError {
    case unterminatedQuote
    case missingRedirectTarget
    case emptyCommand
    case syntax(String)

    var errorDescription: String? {
        switch self {
        case .unterminatedQuote:     return "syntax error: unterminated quote"
        case .missingRedirectTarget: return "syntax error: expected file after redirect"
        case .emptyCommand:          return "syntax error: empty command"
        case .syntax(let m):         return "syntax error: \(m)"
        }
    }
}

struct Redirect {
    enum Kind { case truncate, append }
    let kind: Kind
    let target: String
}

struct ParsedCommand {
    var args: [String]
    var redirects: [Redirect]
    var name: String { args.first ?? "" }
}

struct ParsedPipeline {
    var stages: [ParsedCommand]
}

enum CommandParser {

    private enum Token: Equatable {
        case word(String)
        case pipe
        case redirect(append: Bool)
        case semicolon
    }

    static func parse(_ line: String, expand: (String) -> String) throws -> [ParsedPipeline] {
        let tokens = try tokenize(line, expand: expand)
        return try assemble(tokens)
    }

    private static func tokenize(_ line: String, expand: (String) -> String) throws -> [Token] {
        var tokens: [Token] = []
        var current = ""
        var hasWord = false
        let chars = Array(line)
        var i = 0

        func flushWord() {
            if hasWord {
                tokens.append(.word(current))
                current = ""
                hasWord = false
            }
        }

        while i < chars.count {
            let c = chars[i]
            switch c {
            case " ", "\t":
                flushWord()
                i += 1

            case "|":
                flushWord()
                tokens.append(.pipe)
                i += 1

            case ";":
                flushWord()
                tokens.append(.semicolon)
                i += 1

            case ">":
                flushWord()
                if i + 1 < chars.count && chars[i + 1] == ">" {
                    tokens.append(.redirect(append: true))
                    i += 2
                } else {
                    tokens.append(.redirect(append: false))
                    i += 1
                }

            case "'":
                hasWord = true
                i += 1
                var closed = false
                while i < chars.count {
                    if chars[i] == "'" { closed = true; i += 1; break }
                    current.append(chars[i]); i += 1
                }
                if !closed { throw ParseError.unterminatedQuote }

            case "\"":
                hasWord = true
                i += 1
                var closed = false
                while i < chars.count {
                    let d = chars[i]
                    if d == "\"" { closed = true; i += 1; break }
                    if d == "\\" && i + 1 < chars.count {
                        let next = chars[i + 1]
                        if next == "\"" || next == "\\" || next == "$" {
                            current.append(next); i += 2; continue
                        }
                    }
                    if d == "$" {
                        i += 1
                        current.append(readVariable(chars, &i, expand: expand))
                        continue
                    }
                    current.append(d); i += 1
                }
                if !closed { throw ParseError.unterminatedQuote }

            case "\\":
                hasWord = true
                if i + 1 < chars.count {
                    current.append(chars[i + 1]); i += 2
                } else {
                    i += 1
                }

            case "$":
                hasWord = true
                i += 1
                current.append(readVariable(chars, &i, expand: expand))

            default:
                hasWord = true
                current.append(c); i += 1
            }
        }
        flushWord()
        return tokens
    }

    private static func readVariable(_ chars: [Character], _ i: inout Int,
                                     expand: (String) -> String) -> String {
        guard i < chars.count else { return "$" }
        if chars[i] == "{" {
            i += 1
            var name = ""
            while i < chars.count && chars[i] != "}" { name.append(chars[i]); i += 1 }
            if i < chars.count { i += 1 }
            return expand(name)
        }
        if chars[i] == "?" || chars[i] == "$" {
            let name = String(chars[i])
            i += 1
            return expand(name)
        }
        var name = ""
        while i < chars.count {
            let c = chars[i]
            if c.isLetter || c.isNumber || c == "_" { name.append(c); i += 1 }
            else { break }
        }
        if name.isEmpty { return "$" }
        return expand(name)
    }

    private static func assemble(_ tokens: [Token]) throws -> [ParsedPipeline] {
        var pipelines: [ParsedPipeline] = []
        var stages: [ParsedCommand] = []
        var args: [String] = []
        var redirects: [Redirect] = []

        func finishCommand() throws {
            if args.isEmpty && redirects.isEmpty { return }
            guard !args.isEmpty else { throw ParseError.emptyCommand }
            stages.append(ParsedCommand(args: args, redirects: redirects))
            args = []
            redirects = []
        }

        func finishPipeline() throws {
            try finishCommand()
            if !stages.isEmpty {
                pipelines.append(ParsedPipeline(stages: stages))
                stages = []
            }
        }

        var idx = 0
        while idx < tokens.count {
            switch tokens[idx] {
            case .word(let w):
                args.append(w)
            case .pipe:
                try finishCommand()
                guard !stages.isEmpty else { throw ParseError.syntax("unexpected '|'") }
            case .semicolon:
                try finishPipeline()
            case .redirect(let append):
                guard idx + 1 < tokens.count, case .word(let target) = tokens[idx + 1] else {
                    throw ParseError.missingRedirectTarget
                }
                redirects.append(Redirect(kind: append ? .append : .truncate, target: target))
                idx += 1
            }
            idx += 1
        }
        try finishPipeline()
        return pipelines
    }
}
