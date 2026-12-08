import Foundation
import SwiftUI

struct TerminalBlock: Identifiable {
    enum Kind { case input, output, banner }
    let id: UUID
    let kind: Kind
    let text: String
    let prompt: String?

    init(id: UUID = UUID(), kind: Kind, text: String, prompt: String? = nil) {
        self.id = id
        self.kind = kind
        self.text = text
        self.prompt = prompt
    }
}

final class TerminalSession: ObservableObject, Identifiable, @unchecked Sendable {

    let id = UUID()
    @Published var title: String
    @Published var blocks: [TerminalBlock] = []

    var cwd: String
    var lastExitCode: Int32 = 0

    let environment = ShellEnvironment()
    lazy var engine = ShellEngine(session: self)

    let methodName: String
    let methodCredit: String
    let accessLevel: AccessLevel
    let deviceModel: String
    let iosVersion: IOSVersion
    let handle: FileHandle
    let homeDirectory: String

    var historyCursor: Int?

    @Published private(set) var interactiveSSH: InteractiveSSHSession?
    private var remotePrompt = ""

    @Published var pendingSSHPassword: SSHRequest?
    @Published private(set) var isConnectingSSH = false
    private var spinnerBlockID: UUID?

    let activationNote: String?

    init(title: String, resolved: ResolvedAccess, handle: FileHandle,
         deviceModel: String, iosVersion: IOSVersion,
         homeDirectory: String = "/var/mobile", activationNote: String? = nil) {
        self.activationNote = activationNote
        self.title = title
        self.handle = handle
        self.deviceModel = deviceModel
        self.iosVersion = iosVersion
        self.homeDirectory = homeDirectory
        self.methodName = resolved.primary.name
        self.methodCredit = resolved.primary.credit
        self.accessLevel = resolved.effectiveLevel

        self.cwd = handle.isDirectory(at: homeDirectory) ? homeDirectory : "/"

        environment.seed(home: cwd,
                         device: deviceModel,
                         iosVersion: iosVersion.description,
                         method: resolved.primary.id,
                         level: resolved.effectiveLevel.badge)

        printBanner(resolved: resolved)
    }

    var prompt: String {
        if interactiveSSH != nil { return remotePrompt }
        let home = environment.get("HOME") ?? homeDirectory
        var dir = cwd
        if dir == home { dir = "~" }
        else if dir.hasPrefix(home + "/") { dir = "~" + dir.dropFirst(home.count) }
        return "mobile@pwnsh \(dir) % "
    }

    func resolve(_ path: String) -> String {
        PathUtil.resolve(path, cwd: cwd,
                         home: environment.get("HOME") ?? homeDirectory)
    }

    func submit(_ line: String) {
        guard !isConnectingSSH, pendingSSHPassword == nil else { return }

        let remote = interactiveSSH != nil
        blocks.append(TerminalBlock(kind: .input, text: line,
                                    prompt: remote ? remotePrompt : prompt))
        historyCursor = nil

        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }

        if remote {
            if ["exit", "logout", "~."].contains(trimmed.lowercased()) {
                endInteractiveSSH()
                blocks.append(TerminalBlock(
                    kind: .output, text: "[back on local terminal]\n", prompt: nil))
            } else {
                interactiveSSH?.send(line + "\n")
            }
            return
        }

        let output = engine.execute(line)
        CommandLog.shared.record(line: line, exitCode: lastExitCode,
                                 outputLines: output.split(separator: "\n").count)

        if output.contains(MetaCommands.clearSentinel) {
            let tail = output.components(separatedBy: MetaCommands.clearSentinel).last ?? ""
            blocks.removeAll()
            if !tail.isEmpty {
                blocks.append(TerminalBlock(kind: .output, text: tail, prompt: nil))
            }
            return
        }

        if !output.isEmpty {
            blocks.append(TerminalBlock(kind: .output, text: output, prompt: nil))
        }
    }

    var hasInteractiveSSH: Bool { interactiveSSH != nil }

    @discardableResult
    func runSSH(_ request: SSHRequest) -> Bool {
        if interactiveSSH != nil { endInteractiveSSH() }
        if request.password.isEmpty {
            DispatchQueue.main.async { self.pendingSSHPassword = request }
        } else {
            beginSSH(request)
        }
        return true
    }

    func completeSSHLogin(password: String) {
        guard let pending = pendingSSHPassword else { return }
        pendingSSHPassword = nil

        blocks.append(TerminalBlock(
            kind: .input,
            text: String(repeating: "\u{2022}", count: max(password.count, 1)),
            prompt: "\(pending.username)@\(pending.host)'s password: "))

        let request = SSHRequest(host: pending.host, port: pending.port,
                                 username: pending.username, password: password,
                                 command: pending.command)
        beginSSH(request)
    }

    private func beginSSH(_ request: SSHRequest) {
        isConnectingSSH = true
        startSpinner(host: request.host, port: request.port)

        Task.detached { [weak self] in
            guard let self else { return }
            do {
                if request.command.isEmpty {
                    try await self.connectSSH(request)
                } else {
                    let output = try await SSHExecRunner.run(
                        host: request.host, port: request.port,
                        username: request.username, password: request.password,
                        command: request.command)
                    DispatchQueue.main.async { self.appendOutput(output) }
                }
                DispatchQueue.main.async { self.finishConnecting() }
            } catch {
                DispatchQueue.main.async {
                    self.finishConnecting()
                    self.appendOutput("ssh: \(error.localizedDescription)\n")
                }
            }
        }
    }

    private func connectSSH(_ request: SSHRequest) async throws {
        let session = InteractiveSSHSession(
            outputHandler: { [weak self] text in self?.appendRemoteOutput(text) },
            closeHandler: { [weak self] in self?.handleSSHClose() }
        )
        do {
            try await session.start(host: request.host, port: request.port,
                                    username: request.username,
                                    password: request.password)
        } catch {
            session.close()
            throw error
        }

        await MainActor.run {
            self.remotePrompt = "\(request.username)@\(request.host) % "
            self.interactiveSSH = session
            self.appendOutput("Connected to \(request.host). " +
                              "Type `exit` to return to pwnsh.\n")
        }
    }

    func sendToInteractiveSSH(_ line: String) {
        interactiveSSH?.send(line)
    }

    func endInteractiveSSH() {
        guard let session = interactiveSSH else { return }
        interactiveSSH = nil
        remotePrompt = ""
        session.close()
    }

    // spinner for ssh connecting state

    private func startSpinner(host: String, port: Int) {
        let frames = ["⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏"]
        Task.detached { [weak self] in
            guard let self else { return }
            var index = 0
            var active = true
            while active {
                active = await MainActor.run { self.isConnectingSSH }
                guard active else { break }
                let frame = frames[index % frames.count]
                index += 1
                let text = "\(frame) ssh → \(host):\(port) · authenticating"
                DispatchQueue.main.async { self.updateSpinner(text) }
                try? await Task.sleep(nanoseconds: 110_000_000)
            }
        }
    }

    private func updateSpinner(_ text: String) {
        if let id = spinnerBlockID,
           let index = blocks.firstIndex(where: { $0.id == id }) {
            blocks[index] = TerminalBlock(id: id, kind: .output, text: text, prompt: nil)
        } else {
            let id = UUID()
            spinnerBlockID = id
            blocks.append(TerminalBlock(id: id, kind: .output, text: text, prompt: nil))
        }
    }

    private func finishConnecting() {
        isConnectingSSH = false
        if let id = spinnerBlockID,
           let index = blocks.firstIndex(where: { $0.id == id }) {
            blocks.remove(at: index)
        }
        spinnerBlockID = nil
    }

    private func appendRemoteOutput(_ text: String) {
        DispatchQueue.main.async { [weak self] in
            guard let self, !text.isEmpty else { return }
            if let last = self.blocks.last, last.kind == .output,
               self.interactiveSSH != nil {
                let merged = last.text + text
                self.blocks[self.blocks.count - 1] =
                    TerminalBlock(id: last.id, kind: .output, text: merged, prompt: nil)
            } else {
                self.blocks.append(TerminalBlock(kind: .output, text: text, prompt: nil))
            }
            if self.blocks.count > 1000 {
                self.blocks.removeFirst(self.blocks.count - 1000)
            }
        }
    }

    private func appendOutput(_ text: String) {
        guard !text.isEmpty else { return }
        blocks.append(TerminalBlock(kind: .output, text: text, prompt: nil))
        if blocks.count > 1000 {
            blocks.removeFirst(blocks.count - 1000)
        }
    }

    private func handleSSHClose() {
        guard interactiveSSH != nil else { return }
        appendOutput("\nssh: connection closed\n")
        interactiveSSH = nil
        remotePrompt = ""
    }

    func historyPrevious(current: String) -> String? {
        let h = environment.history
        guard !h.isEmpty else { return nil }
        let next = (historyCursor ?? h.count) - 1
        guard next >= 0 else { return nil }
        historyCursor = next
        return h[next]
    }

    func historyNext() -> String? {
        let h = environment.history
        guard let cursor = historyCursor else { return nil }
        let next = cursor + 1
        if next >= h.count { historyCursor = nil; return "" }
        historyCursor = next
        return h[next]
    }

    func completions(for line: String) -> [String] {
        let trimmed = line
        let tokens = trimmed.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
        guard let last = tokens.last else { return [] }

        if tokens.count <= 1 {
            return engine.ordered.map(\.name)
                .filter { $0.hasPrefix(last) }
                .sorted()
        }
        return pathCompletions(for: last)
    }

    private func pathCompletions(for fragment: String) -> [String] {
        let dir: String
        let partial: String
        if fragment.contains("/") {
            dir = resolve(PathUtil.dirname(fragment.hasSuffix("/") ? fragment + "x" : fragment))
            partial = fragment.hasSuffix("/") ? "" : PathUtil.basename(fragment)
        } else {
            dir = cwd
            partial = fragment
        }
        guard let items = try? handle.contentsOfDirectory(at: dir) else { return [] }
        return items
            .filter { $0.name.hasPrefix(partial) }
            .map { $0.isDirectory ? $0.name + "/" : $0.name }
            .sorted()
    }

    private func printBanner(resolved: ResolvedAccess) {
        var banner = ""
        banner += ANSI.color(ANSI.bold + ANSI.green, "pwnsh") + "\n"
        banner += ANSI.color(ANSI.gray,
            "iOS \(iosVersion.detailedDescription) · \(deviceModel)") + "\n"
        banner += "mode: " + ANSI.color(ANSI.cyan,
            resolved.primary.id == "jailed" ? "normal (sandboxed)" : "elevated") + "\n"
        banner += "method: " + ANSI.color(ANSI.cyan, resolved.primary.name)
        banner += " (" + resolved.primary.credit + ")"
        banner += "  access: " + ANSI.color(ANSI.yellow, resolved.effectiveLevel.description) + "\n"
        if let fb = resolved.fallback {
            banner += ANSI.color(ANSI.gray, "fallback: \(fb.name)") + "\n"
        }
        if resolved.mhaActive {
            banner += ANSI.color(ANSI.magenta, "MHA signing identity detected - all container classes") + "\n"
        }
        if let note = activationNote {
            banner += ANSI.color(ANSI.red, note) + "\n"
        }
        banner += ANSI.color(ANSI.gray, "type `help` for commands, `help methods` for access info") + "\n"
        blocks.append(TerminalBlock(kind: .banner, text: banner, prompt: nil))
    }
}

extension TerminalSession: ShellHost {}
