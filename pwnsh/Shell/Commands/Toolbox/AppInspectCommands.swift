import Foundation

enum AppInspectCommands {

    static let all: [Command] = [
        ShellCommand(name: "app-info", summary: "show app bundle details (version, signing, URL schemes, entitlements)", handler: appInfo),
        ShellCommand(name: "pull", summary: "copy a file into pwnsh's documents for export via Files.app", handler: pull)
    ]

    static func appInfo(_ ctx: CommandContext) -> CommandResult {
        let (_, positionals) = ctx.partition()
        guard let bundleID = positionals.first else {
            return .error("app-info: usage: app-info <bundle-id>")
        }

        guard let appPath = findAppBundle(bundleID: bundleID, ctx: ctx) else {
            return .error("app-info: \(bundleID): app bundle not found")
        }

        let infoPath = (appPath as NSString).appendingPathComponent("Info.plist")
        guard let data = try? ctx.handle.readFile(at: infoPath),
              let parsed = try? PlistHelper.parse(data),
              let info = parsed as? [String: Any] else {
            return .error("app-info: could not read Info.plist for \(bundleID)")
        }

        var out = ""

        let bid = (info["CFBundleIdentifier"] as? String) ?? bundleID
        let name = (info["CFBundleDisplayName"] as? String) ??
                   (info["CFBundleName"] as? String) ?? bid
        let version = (info["CFBundleShortVersionString"] as? String) ?? "?"
        let build = (info["CFBundleVersion"] as? String) ?? "?"
        let minOS = (info["MinimumOSVersion"] as? String) ?? "?"
        let executable = (info["CFBundleExecutable"] as? String) ?? "?"

        let header = ctx.colorize ? ANSI.color(ANSI.bold + ANSI.cyan, name) : name
        out += "\(header) (\(bid))\n\n"
        out += "  version:    \(version) (\(build))\n"
        out += "  min iOS:    \(minOS)\n"
        out += "  executable: \(executable)\n"
        out += "  path:       \(appPath)\n"

        if let urlTypes = info["CFBundleURLTypes"] as? [[String: Any]] {
            var schemes: [String] = []
            for urlType in urlTypes {
                if let s = urlType["CFBundleURLSchemes"] as? [String] {
                    schemes.append(contentsOf: s)
                }
            }
            if !schemes.isEmpty {
                out += "  schemes:    \(schemes.joined(separator: ", "))\n"
            }
        }

        if let modes = info["UIBackgroundModes"] as? [String], !modes.isEmpty {
            out += "  bg modes:   \(modes.joined(separator: ", "))\n"
        }

        if let ats = info["NSAppTransportSecurity"] as? [String: Any] {
            if let allowsArbitrary = ats["NSAllowsArbitraryLoads"] as? Bool, allowsArbitrary {
                out += "  ATS:        allows arbitrary loads\n"
            }
        }

        let execPath = (appPath as NSString).appendingPathComponent(executable)
        if let execData = try? ctx.handle.readFile(at: execPath),
           let machoInfo = MachOParser.parse(data: execData) {
            out += "\n"
            let sigLabel = ctx.colorize ? ANSI.color(ANSI.bold, "signing") : "signing"
            out += "  \(sigLabel)\n"
            if let ident = machoInfo.codeSigningIdentifier {
                out += "    identity:   \(ident)\n"
            }
            if let flags = machoInfo.codeSigningFlags {
                out += "    flags:      \(MachOParser.csFlagNames(flags))\n"
            }
        }

        // entitlements and signing from the macho binary
        if let execData = try? ctx.handle.readFile(at: execPath),
           let machoInfo = MachOParser.parse(data: execData),
           let entsXML = machoInfo.entitlementsXML,
           let entsData = entsXML.data(using: .utf8),
           let parsed2 = try? PlistHelper.parse(entsData),
           let ents = parsed2 as? [String: Any] {
            let entLabel = ctx.colorize ? ANSI.color(ANSI.bold, "entitlements") : "entitlements"
            out += "  \(entLabel) (\(ents.count) keys)\n"
            for key in ents.keys.sorted().prefix(20) {
                let val = ents[key]
                let short: String
                if let b = val as? Bool { short = b ? "true" : "false" }
                else if let s = val as? String { short = s }
                else if let arr = val as? [String] { short = "[\(arr.joined(separator: ", "))]" }
                else { short = "\(val ?? "nil")" }
                out += "    \(key) = \(short)\n"
            }
            if ents.count > 20 {
                out += "    ... and \(ents.count - 20) more\n"
            }
        }

        let enumerator = ContainerEnumerator(handle: ctx.handle)
        let containers = enumerator.enumerateAll().filter { $0.bundleID == bid }
        if !containers.isEmpty {
            let cLabel = ctx.colorize ? ANSI.color(ANSI.bold, "containers") : "containers"
            out += "\n  \(cLabel)\n"
            for c in containers {
                out += "    [\(c.containerClass.label)] \(c.path)\n"
            }
        }

        return .ok(out)
    }

    static func pull(_ ctx: CommandContext) -> CommandResult {
        let (_, positionals) = ctx.partition()
        guard let srcArg = positionals.first else {
            return .error("pull: usage: pull <path> [dest-name]")
        }

        let srcPath = ctx.resolve(srcArg)
        guard ctx.handle.fileExists(at: srcPath) else {
            return .error("pull: \(srcPath): no such file")
        }
        guard !ctx.handle.isDirectory(at: srcPath) else {
            return .error("pull: \(srcPath): is a directory (pull works on files)")
        }

        let destName = positionals.count > 1 ? positionals[1] : PathUtil.basename(srcPath)
        let docsDir = documentsDirectory()
        let destPath = (docsDir as NSString).appendingPathComponent(destName)

        do {
            let data = try ctx.handle.readFile(at: srcPath)
            let fm = FileManager.default
            if !fm.fileExists(atPath: docsDir) {
                try fm.createDirectory(atPath: docsDir, withIntermediateDirectories: true)
            }
            try data.write(to: URL(fileURLWithPath: destPath))
            let size = Formatters.humanSize(Int64(data.count))
            return .ok("pulled \(PathUtil.basename(srcPath)) (\(size)) -> Documents/\(destName)\n" +
                       "export via Files.app: On My iPhone > pwnsh > \(destName)\n")
        } catch {
            return .error("pull: \(error.localizedDescription)")
        }
    }

    private static func documentsDirectory() -> String {
        let paths = NSSearchPathForDirectoriesInDomains(.documentDirectory, .userDomainMask, true)
        return paths.first ?? "/var/mobile/Documents"
    }

    static func findAppBundle(bundleID: String, ctx: CommandContext) -> String? {
        if ctx.handle.isDirectory(at: "/Applications") {
            if let apps = try? ctx.handle.contentsOfDirectory(at: "/Applications") {
                for app in apps where app.name.hasSuffix(".app") {
                    let infoPath = (app.path as NSString).appendingPathComponent("Info.plist")
                    if let data = try? ctx.handle.readFile(at: infoPath),
                       let parsed = try? PlistHelper.parse(data),
                       let plist = parsed as? [String: Any],
                       let bid = plist["CFBundleIdentifier"] as? String,
                       bid == bundleID {
                        return app.path
                    }
                }
            }
        }

        let bundleRoot = "/var/mobile/Containers/Bundle/Application"
        if ctx.handle.isDirectory(at: bundleRoot) {
            if let uuids = try? ctx.handle.contentsOfDirectory(at: bundleRoot) {
                for uuid in uuids where uuid.isDirectory {
                    if let apps = try? ctx.handle.contentsOfDirectory(at: uuid.path) {
                        for app in apps where app.name.hasSuffix(".app") {
                            let infoPath = (app.path as NSString).appendingPathComponent("Info.plist")
                            if let data = try? ctx.handle.readFile(at: infoPath),
                               let parsed = try? PlistHelper.parse(data),
                               let plist = parsed as? [String: Any],
                               let bid = plist["CFBundleIdentifier"] as? String,
                               bid == bundleID {
                                return app.path
                            }
                        }
                    }
                }
            }
        }

        return nil
    }
}
