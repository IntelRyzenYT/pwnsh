import Foundation

struct PipelineExecutor {

    let engine: ShellEngine
    var session: ShellHost { engine.session }

    func run(_ pipeline: ParsedPipeline) -> String {
        var terminalOut = ""
        var carry = ""
        let stages = pipeline.stages

        for (index, rawStage) in stages.enumerated() {
            let stage = engine.applyAliases(rawStage)
            let isLast = index == stages.count - 1
            let redirected = !stage.redirects.isEmpty
            let colorize = isLast && !redirected

            guard let command = engine.command(named: stage.name) else {
                terminalOut += "pwnsh: \(stage.name): command not found\n"
                session.lastExitCode = 127
                carry = ""
                continue
            }

            let ctx = CommandContext(args: stage.args, stdin: carry,
                                     colorize: colorize, session: session)
            let result = command.run(ctx)
            session.lastExitCode = result.exitCode

            if !result.stderr.isEmpty {
                terminalOut += ensureNewline(ANSI.strip(result.stderr))
            }

            if redirected {
                applyRedirects(stage.redirects, output: result.stdout, into: &terminalOut)
                carry = ""
            } else if isLast {
                terminalOut += result.stdout
                carry = ""
            } else {
                carry = ANSI.strip(result.stdout)
            }
        }
        return terminalOut
    }

    private func applyRedirects(_ redirects: [Redirect], output: String,
                                into terminalOut: inout String) {
        let plain = ANSI.strip(output)
        for redirect in redirects {
            let path = session.resolve(redirect.target)
            do {
                var data = Data(plain.utf8)
                if redirect.kind == .append, session.handle.fileExists(at: path) {
                    let existing = try session.handle.readFile(at: path)
                    data = existing + data
                }
                try session.handle.writeFile(at: path, data: data)
            } catch {
                terminalOut += ensureNewline(error.localizedDescription)
            }
        }
    }

    private func ensureNewline(_ s: String) -> String {
        s.hasSuffix("\n") || s.isEmpty ? s : s + "\n"
    }
}
