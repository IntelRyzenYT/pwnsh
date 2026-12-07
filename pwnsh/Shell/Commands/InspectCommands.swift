import Foundation

enum InspectCommands {

    static let all: [Command] = [
        ShellCommand(name: "stat", summary: "show detailed file metadata", handler: stat),
        ShellCommand(name: "file", summary: "identify file type by content", handler: file),
        ShellCommand(name: "du", summary: "estimate space usage (-s -h)", handler: du),
        ShellCommand(name: "hexdump", summary: "canonical hex + ASCII dump", handler: hexdump),
        ShellCommand(name: "xxd", summary: "hex dump", handler: xxd),
        ShellCommand(name: "strings", summary: "print printable strings in a file", handler: strings)
    ]

    static func stat(_ ctx: CommandContext) -> CommandResult {
        let (_, positionals) = ctx.partition()
        guard !positionals.isEmpty else { return .error("stat: missing operand") }
        var out = ""
        var stderr = ""
        var exit: Int32 = 0
        for arg in positionals {
            let path = ctx.resolve(arg)
            do {
                let a = try ctx.handle.fileAttributes(at: path)
                out += "  File: \(path)"
                if let dest = a.symlinkDestination { out += " -> \(dest)" }
                out += "\n"
                out += "  Size: \(a.size)\tBlocks: \(a.blocks)\tType: \(typeName(a.type))\n"
                out += "Access: (\(a.octalPermissions)/\(a.symbolicPermissions))  "
                out += "Uid: (\(a.ownerID)/\(a.ownerName ?? "?"))  "
                out += "Gid: (\(a.groupID)/\(a.groupName ?? "?"))\n"
                out += " Inode: \(a.inode)\tLinks: \(a.linkCount)\tDevice: \(a.deviceID)\n"
                out += "Modify: \(Formatters.statDate(a.modificationDate))\n"
                out += "Access: \(Formatters.statDate(a.accessDate))\n"
                out += "Create: \(Formatters.statDate(a.creationDate))\n"
            } catch {
                stderr += "stat: \(error.localizedDescription)\n"; exit = 1
            }
        }
        return CommandResult(stdout: out, stderr: stderr, exitCode: exit)
    }

    private static func typeName(_ t: FileItemType) -> String {
        switch t {
        case .directory: return "directory"
        case .symlink: return "symbolic link"
        case .regular: return "regular file"
        case .executable: return "regular file (executable)"
        case .socket: return "socket"
        case .fifo: return "fifo"
        case .blockDevice: return "block device"
        case .characterDevice: return "character device"
        case .unknown: return "unknown"
        }
    }

    static func file(_ ctx: CommandContext) -> CommandResult {
        let (_, positionals) = ctx.partition()
        guard !positionals.isEmpty else { return .error("file: missing operand") }
        var out = ""
        for arg in positionals {
            let path = ctx.resolve(arg)
            guard ctx.handle.fileExists(at: path) else {
                out += "\(arg): cannot open (No such file or directory)\n"; continue
            }
            if ctx.handle.isDirectory(at: path) {
                out += "\(arg): directory\n"; continue
            }
            if let attr = try? ctx.handle.fileAttributes(at: path), attr.type == .symlink {
                out += "\(arg): symbolic link to \(attr.symlinkDestination ?? "?")\n"; continue
            }
            let data = (try? ctx.handle.readFile(at: path)) ?? Data()
            out += "\(arg): \(identify(data))\n"
        }
        return .ok(out)
    }

    // identify by magic bytes
    static func identify(_ data: Data) -> String {
        if data.isEmpty { return "empty" }
        let b = [UInt8](data.prefix(16))
        func starts(_ sig: [UInt8]) -> Bool { b.count >= sig.count && Array(b.prefix(sig.count)) == sig }

        if starts([0xCA, 0xFE, 0xBA, 0xBE]) { return "Mach-O universal binary" }
        if starts([0xCF, 0xFA, 0xED, 0xFE]) { return "Mach-O 64-bit executable" }
        if starts([0xCE, 0xFA, 0xED, 0xFE]) { return "Mach-O 32-bit executable" }
        if starts([0x7F, 0x45, 0x4C, 0x46]) { return "ELF executable" }
        if starts([0x89, 0x50, 0x4E, 0x47]) { return "PNG image data" }
        if starts([0xFF, 0xD8, 0xFF]) { return "JPEG image data" }
        if starts([0x47, 0x49, 0x46, 0x38]) { return "GIF image data" }
        if starts([0x50, 0x4B, 0x03, 0x04]) { return "Zip archive data" }
        if starts([0x62, 0x70, 0x6C, 0x69, 0x73, 0x74]) { return "Apple binary property list" }
        if starts([0x3C, 0x3F, 0x78, 0x6D, 0x6C]) { return "XML document text" }
        if starts([0x25, 0x50, 0x44, 0x46]) { return "PDF document" }

        let sample = data.prefix(4096)
        if sample.contains(0) { return "data" }
        if String(data: sample, encoding: .utf8) != nil { return "ASCII text" }
        return "data"
    }

    static func du(_ ctx: CommandContext) -> CommandResult {
        let (flags, positionals) = ctx.partition()
        let opts = Set(flags.flatMap { $0.dropFirst() })
        let summarize = opts.contains("s")
        let human = opts.contains("h")
        let targets = positionals.isEmpty ? [ctx.cwd] : positionals.map { ctx.resolve($0) }

        var out = ""
        var stderr = ""
        var exit: Int32 = 0
        for target in targets {
            guard ctx.handle.fileExists(at: target) else {
                stderr += "du: \(target): No such file or directory\n"; exit = 1; continue
            }
            let total = duWalk(target, ctx: ctx, summarize: summarize, human: human, out: &out)
            if summarize {
                out += "\(sizeCol(total, human: human))\t\(target)\n"
            }
        }
        return CommandResult(stdout: out, stderr: stderr, exitCode: exit)
    }

    @discardableResult
    private static func duWalk(_ path: String, ctx: CommandContext,
                               summarize: Bool, human: Bool, out: inout String) -> Int64 {
        guard let attr = try? ctx.handle.fileAttributes(at: path) else { return 0 }
        if attr.type != .directory {
            return attr.size
        }
        var total: Int64 = 0
        if let items = try? ctx.handle.contentsOfDirectory(at: path) {
            for item in items {
                total += duWalk(item.path, ctx: ctx, summarize: summarize, human: human, out: &out)
            }
        }
        if !summarize {
            out += "\(sizeCol(total, human: human))\t\(path)\n"
        }
        return total
    }

    private static func sizeCol(_ bytes: Int64, human: Bool) -> String {
        human ? Formatters.humanSize(bytes) : "\((bytes + 1023) / 1024)"
    }

    static func hexdump(_ ctx: CommandContext) -> CommandResult {
        let data = inputData(ctx)
        return .ok(canonicalHex(data))
    }

    static func xxd(_ ctx: CommandContext) -> CommandResult {
        let data = inputData(ctx)
        var out = ""
        var offset = 0
        let bytes = [UInt8](data)
        while offset < bytes.count {
            let chunk = Array(bytes[offset..<min(offset + 16, bytes.count)])
            var hex = ""
            for (i, byte) in chunk.enumerated() {
                hex += String(format: "%02x", byte)
                if i % 2 == 1 { hex += " " }
            }
            let hexWidth = 40
            let ascii = chunk.map { (32...126).contains($0) ? String(UnicodeScalar($0)) : "." }.joined()
            out += String(format: "%08x: %@ %@\n", offset, Formatters.pad(hex, hexWidth), ascii)
            offset += 16
        }
        return .ok(out)
    }

    // canonical hex+ascii layout
    private static func canonicalHex(_ data: Data) -> String {
        var out = ""
        let bytes = [UInt8](data)
        var offset = 0
        while offset < bytes.count {
            let chunk = Array(bytes[offset..<min(offset + 16, bytes.count)])
            var hex = ""
            for i in 0..<16 {
                if i < chunk.count { hex += String(format: "%02x ", chunk[i]) }
                else { hex += "   " }
                if i == 7 { hex += " " }
            }
            let ascii = chunk.map { (32...126).contains($0) ? String(UnicodeScalar($0)) : "." }.joined()
            out += String(format: "%08x  %@ |%@|\n", offset, hex, ascii)
            offset += 16
        }
        out += String(format: "%08x\n", bytes.count)
        return out
    }

    private static func inputData(_ ctx: CommandContext) -> Data {
        let (_, positionals) = ctx.partition()
        if let first = positionals.first {
            return (try? ctx.handle.readFile(at: ctx.resolve(first))) ?? Data()
        }
        return Data(ctx.stdin.utf8)
    }

    static func strings(_ ctx: CommandContext) -> CommandResult {
        let (flags, positionals) = ctx.partition()
        var minLen = 4
        for f in flags {
            if f.hasPrefix("-n"), let n = Int(f.dropFirst(2)) { minLen = n }
        }
        let data: Data
        if let first = positionals.first {
            data = (try? ctx.handle.readFile(at: ctx.resolve(first))) ?? Data()
        } else {
            data = Data(ctx.stdin.utf8)
        }

        var out = ""
        var current = ""
        for byte in data {
            if (32...126).contains(byte) {
                current.append(Character(UnicodeScalar(byte)))
            } else {
                if current.count >= minLen { out += current + "\n" }
                current = ""
            }
        }
        if current.count >= minLen { out += current + "\n" }
        return .ok(out)
    }
}
