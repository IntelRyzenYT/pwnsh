import Foundation

enum BinaryInspectCommands {

    static let all: [Command] = [
        ShellCommand(name: "macho-info", summary: "Mach-O details: arch, load commands, dylibs, signing", handler: machoInfo),
        ShellCommand(name: "dyld-cache-list", summary: "list images in the dyld shared cache", handler: dyldCacheList)
    ]

    static func machoInfo(_ ctx: CommandContext) -> CommandResult {
        let (flags, positionals) = ctx.partition()
        guard let arg = positionals.first else {
            return .error("macho-info: usage: macho-info <path>")
        }

        let path = ctx.resolve(arg)
        guard ctx.handle.fileExists(at: path) else {
            return .error("macho-info: \(path): no such file")
        }

        let data: Data
        do { data = try ctx.handle.readFile(at: path) }
        catch { return .error("macho-info: \(error.localizedDescription)") }

        guard let info = MachOParser.parse(data: data) else {
            return .error("macho-info: \(PathUtil.basename(path)): not a Mach-O binary")
        }

        let verbose = flags.contains("-v") || flags.contains("--verbose")
        var out = ""

        let name = ctx.colorize ? ANSI.color(ANSI.bold + ANSI.cyan, PathUtil.basename(path)) : PathUtil.basename(path)
        out += "\(name)\n"
        out += "  type:   \(MachOParser.fileTypeName(info.fileType))\n"
        out += "  arch:   \(MachOParser.cpuTypeName(info.cpuType))\(info.is64Bit ? " (64-bit)" : " (32-bit)")\n"

        if let minOS = info.minOSVersion {
            out += "  min OS: \(minOS)\n"
        }

        if let ident = info.codeSigningIdentifier {
            out += "  signed: \(ident)\n"
        }
        if let flags = info.codeSigningFlags {
            out += "  flags:  \(MachOParser.csFlagNames(flags))\n"
        }

        let dylibs = info.loadCommands.filter {
            [0x0c, 0x0d, 0x18, 0x8000001c, 0x8000001d].contains($0.cmd) && $0.detail != nil
        }
        if !dylibs.isEmpty {
            let label = ctx.colorize ? ANSI.color(ANSI.bold, "linked dylibs") : "linked dylibs"
            out += "\n  \(label) (\(dylibs.count))\n"
            for lc in dylibs {
                out += "    \(lc.detail ?? "?")\n"
            }
        }

        if verbose {
            let label = ctx.colorize ? ANSI.color(ANSI.bold, "load commands") : "load commands"
            out += "\n  \(label) (\(info.loadCommands.count))\n"
            for lc in info.loadCommands {
                var line = "    \(Formatters.pad(lc.name, 30))"
                if let d = lc.detail { line += " \(d)" }
                out += line + "\n"
            }
        }

        if let xml = info.entitlementsXML {
            let label = ctx.colorize ? ANSI.color(ANSI.bold, "entitlements") : "entitlements"
            out += "\n  \(label)\n"
            if let entsData = xml.data(using: .utf8),
               let obj = try? PlistHelper.parse(entsData),
               let pretty = try? PlistHelper.prettyXML(obj) {
                for line in pretty.components(separatedBy: "\n") {
                    out += "    \(line)\n"
                }
            } else {
                for line in xml.components(separatedBy: "\n") {
                    out += "    \(line)\n"
                }
            }
        }

        return .ok(out)
    }

    static func dyldCacheList(_ ctx: CommandContext) -> CommandResult {
        let (_, positionals) = ctx.partition()
        let filter = positionals.first

        let cachePaths = [
            "/System/Library/Caches/com.apple.dyld",
            "/System/Cryptexes/OS/System/Library/Caches/com.apple.dyld",
            "/var/db/dyld"
        ]

        for cacheDir in cachePaths {
            guard ctx.handle.isDirectory(at: cacheDir) else { continue }
            guard let items = try? ctx.handle.contentsOfDirectory(at: cacheDir) else { continue }

            let mapFiles = items.filter { $0.name.hasSuffix(".map") }
            for mapFile in mapFiles {
                if let data = try? ctx.handle.readFile(at: mapFile.path),
                   let text = String(data: data, encoding: .utf8) {
                    return formatCacheMap(text: text, filter: filter, ctx: ctx, source: mapFile.name)
                }
            }

            let cacheFiles = items.filter { $0.name.contains("dyld_shared_cache") && !$0.name.hasSuffix(".map") }
            if !cacheFiles.isEmpty {
                return listCacheImages(cacheFiles: cacheFiles, filter: filter, ctx: ctx)
            }
        }

        return listFrameworksAsFallback(filter: filter, ctx: ctx)
    }

    private static func formatCacheMap(text: String, filter: String?, ctx: CommandContext, source: String) -> CommandResult {
        let lines = text.components(separatedBy: "\n")
        var images: [String] = []
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
            let parts = trimmed.components(separatedBy: .whitespaces)
            if let path = parts.first(where: { $0.hasPrefix("/") }) {
                images.append(path)
            } else if !parts.isEmpty && parts[0].contains("/") {
                images.append(parts[0])
            }
        }

        if let f = filter {
            images = images.filter { $0.localizedCaseInsensitiveContains(f) }
        }

        images.sort()

        if images.isEmpty {
            return .ok("no images found\(filter != nil ? " matching '\(filter!)'" : "")\n")
        }

        var out = ""
        if ctx.colorize {
            out += ANSI.color(ANSI.dim, "source: \(source)") + "\n"
        } else {
            out += "source: \(source)\n"
        }
        for img in images {
            out += "\(img)\n"
        }
        out += "\n\(images.count) image\(images.count == 1 ? "" : "s")\n"
        return .ok(out)
    }

    // parse the dyld cache header to extract image paths
    private static func listCacheImages(cacheFiles: [FileItem], filter: String?, ctx: CommandContext) -> CommandResult {
        guard let first = cacheFiles.sorted(by: { $0.name < $1.name }).first else {
            return .error("dyld-cache-list: no readable cache file")
        }

        guard let data = try? ctx.handle.readFile(at: first.path) else {
            return .error("dyld-cache-list: cannot read \(first.name)")
        }

        return data.withUnsafeBytes { raw -> CommandResult in
            guard let base = raw.baseAddress, raw.count > 48 else {
                return .error("dyld-cache-list: cache too small")
            }

            let magicBytes = Data(bytes: base, count: min(16, raw.count))
            guard let magic = String(data: magicBytes, encoding: .utf8),
                  magic.hasPrefix("dyld_v1") else {
                return .error("dyld-cache-list: not a valid dyld cache")
            }

            let imagesOffset = base.load(fromByteOffset: 24, as: UInt32.self)
            let imagesCount = base.load(fromByteOffset: 28, as: UInt32.self)

            guard imagesCount > 0, imagesCount < 100000,
                  Int(imagesOffset) + Int(imagesCount) * 32 <= raw.count else {
                return .error("dyld-cache-list: could not parse image table (may need newer parser)")
            }

            var images: [String] = []
            for i in 0..<Int(imagesCount) {
                let entryOffset = Int(imagesOffset) + i * 32
                guard entryOffset + 32 <= raw.count else { break }
                let pathOffset = base.advanced(by: entryOffset + 24).load(as: UInt32.self)
                guard Int(pathOffset) < raw.count else { continue }
                if let path = MachOParser.readCString(base: base, start: Int(pathOffset), limit: raw.count) {
                    images.append(path)
                }
            }

            if let f = filter {
                images = images.filter { $0.localizedCaseInsensitiveContains(f) }
            }
            images.sort()

            if images.isEmpty {
                return .ok("no images found\(filter != nil ? " matching '\(filter!)'" : "")\n")
            }

            var out = ""
            for img in images {
                out += "\(img)\n"
            }
            out += "\n\(images.count) image\(images.count == 1 ? "" : "s") in \(first.name)\n"
            return .ok(out)
        }
    }

    private static func listFrameworksAsFallback(filter: String?, ctx: CommandContext) -> CommandResult {
        let dirs = [
            "/System/Library/Frameworks",
            "/System/Library/PrivateFrameworks",
            "/usr/lib"
        ]

        var images: [String] = []
        for dir in dirs {
            guard ctx.handle.isDirectory(at: dir) else { continue }
            guard let items = try? ctx.handle.contentsOfDirectory(at: dir) else { continue }
            for item in items {
                if item.name.hasSuffix(".framework") || item.name.hasSuffix(".dylib") {
                    images.append(item.path)
                }
            }
        }

        if let f = filter {
            images = images.filter { $0.localizedCaseInsensitiveContains(f) }
        }
        images.sort()

        if images.isEmpty {
            return .ok("no dyld cache found and no frameworks accessible\n")
        }

        var out = "(dyld cache not directly readable; listing framework/dylib paths)\n"
        for img in images {
            out += "\(img)\n"
        }
        out += "\n\(images.count) image\(images.count == 1 ? "" : "s")\n"
        return .ok(out)
    }
}
