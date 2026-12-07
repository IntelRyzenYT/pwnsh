import Foundation

enum ReconCommands {

    static let all: [Command] = [
        ShellCommand(name: "sandbox-profile", summary: "display a sandbox profile by name", handler: sandboxProfile),
        ShellCommand(name: "services", summary: "list LaunchDaemons and LaunchAgents", handler: services),
        ShellCommand(name: "xpc-services", summary: "enumerate XPC services in app bundles", handler: xpcServices),
        ShellCommand(name: "frameworks", summary: "list frameworks (--private for PrivateFrameworks)", handler: frameworks)
    ]

    static func sandboxProfile(_ ctx: CommandContext) -> CommandResult {
        let (_, positionals) = ctx.partition()
        guard let name = positionals.first else {
            return listProfiles(ctx)
        }

        let profilesDir = "/System/Library/Sandbox/Profiles"
        var filename = name
        if !filename.hasSuffix(".sb") { filename += ".sb" }
        let path = (profilesDir as NSString).appendingPathComponent(filename)

        guard ctx.handle.fileExists(at: path) else {
            return .error("sandbox-profile: \(filename): not found in \(profilesDir)")
        }

        do {
            let data = try ctx.handle.readFile(at: path)
            guard let text = String(data: data, encoding: .utf8) else {
                return .error("sandbox-profile: \(filename): not valid UTF-8")
            }
            var out = ""
            if ctx.colorize {
                out += ANSI.color(ANSI.bold + ANSI.cyan, "--- \(filename) ---") + "\n"
            } else {
                out += "--- \(filename) ---\n"
            }
            out += text
            if !text.hasSuffix("\n") { out += "\n" }
            return .ok(out)
        } catch {
            return .error("sandbox-profile: \(error.localizedDescription)")
        }
    }

    private static func listProfiles(_ ctx: CommandContext) -> CommandResult {
        let dir = "/System/Library/Sandbox/Profiles"
        guard ctx.handle.isDirectory(at: dir) else {
            return .error("sandbox-profile: \(dir): not accessible")
        }
        do {
            let items = try ctx.handle.contentsOfDirectory(at: dir)
            let profiles = items.filter { $0.name.hasSuffix(".sb") }.map { $0.name }
            if profiles.isEmpty { return .ok("no sandbox profiles found\n") }
            var out = ""
            for p in profiles.sorted() {
                out += "\(p)\n"
            }
            out += "\n\(profiles.count) profile\(profiles.count == 1 ? "" : "s")\n"
            return .ok(out)
        } catch {
            return .error("sandbox-profile: \(error.localizedDescription)")
        }
    }

    static func services(_ ctx: CommandContext) -> CommandResult {
        let (flags, _) = ctx.partition()
        let verbose = Set(flags.flatMap { $0.dropFirst() }).contains("l")

        let daemonDirs = [
            "/System/Library/LaunchDaemons",
            "/Library/LaunchDaemons"
        ]
        let agentDirs = [
            "/System/Library/LaunchAgents",
            "/Library/LaunchAgents",
            "/var/mobile/Library/LaunchAgents"
        ]

        var out = ""
        var total = 0

        for dir in daemonDirs {
            let (section, count) = listServices(dir: dir, label: "LaunchDaemons", ctx: ctx, verbose: verbose)
            out += section; total += count
        }
        for dir in agentDirs {
            let (section, count) = listServices(dir: dir, label: "LaunchAgents", ctx: ctx, verbose: verbose)
            out += section; total += count
        }

        if total == 0 {
            return .ok("no launch services found (needs filesystem access)\n")
        }
        out += "\n\(total) service\(total == 1 ? "" : "s")\n"
        return .ok(out)
    }

    private static func listServices(dir: String, label: String, ctx: CommandContext, verbose: Bool) -> (String, Int) {
        guard ctx.handle.isDirectory(at: dir) else { return ("", 0) }
        guard let items = try? ctx.handle.contentsOfDirectory(at: dir) else { return ("", 0) }
        let plists = items.filter { $0.name.hasSuffix(".plist") }.sorted { $0.name < $1.name }
        guard !plists.isEmpty else { return ("", 0) }

        var out = ""
        let header = ctx.colorize ? ANSI.color(ANSI.bold + ANSI.cyan, dir) : dir
        out += "\(header)\n"

        for item in plists {
            if let data = try? ctx.handle.readFile(at: item.path),
               let parsed = try? PlistHelper.parse(data),
               let plist = parsed as? [String: Any] {

                let svcLabel = (plist["Label"] as? String) ?? item.name.replacingOccurrences(of: ".plist", with: "")
                let program = (plist["Program"] as? String) ??
                    (plist["ProgramArguments"] as? [String])?.first ?? "-"

                let name = ctx.colorize ? ANSI.color(ANSI.green, svcLabel) : svcLabel

                if verbose {
                    let machServices = (plist["MachServices"] as? [String: Any])?.keys.sorted() ?? []
                    out += "  \(name)\n"
                    out += "    binary: \(program)\n"
                    if !machServices.isEmpty {
                        out += "    mach:   \(machServices.joined(separator: ", "))\n"
                    }
                } else {
                    out += "  \(Formatters.pad(name, 50)) \(program)\n"
                }
            } else {
                let name = item.name.replacingOccurrences(of: ".plist", with: "")
                out += "  \(name) (unreadable)\n"
            }
        }

        return (out, plists.count)
    }

    static func xpcServices(_ ctx: CommandContext) -> CommandResult {
        let (_, positionals) = ctx.partition()

        if let bundleID = positionals.first {
            return xpcForApp(bundleID: bundleID, ctx: ctx)
        }

        let systemDirs = [
            "/System/Library/XPCServices",
            "/usr/libexec"
        ]
        var out = ""
        var total = 0

        for dir in systemDirs {
            guard ctx.handle.isDirectory(at: dir) else { continue }
            guard let items = try? ctx.handle.contentsOfDirectory(at: dir) else { continue }
            let xpcs = items.filter { $0.name.hasSuffix(".xpc") }
            guard !xpcs.isEmpty else { continue }

            let header = ctx.colorize ? ANSI.color(ANSI.bold + ANSI.cyan, dir) : dir
            out += "\(header)\n"
            for xpc in xpcs.sorted(by: { $0.name < $1.name }) {
                let name = ctx.colorize ? ANSI.color(ANSI.green, xpc.name) : xpc.name
                out += "  \(name)\n"
                total += 1
            }
        }

        // also check installed app bundles for xpc plugins
        let appDirs = ["/Applications", "/var/mobile/Containers/Bundle/Application"]
        for appDir in appDirs {
            guard ctx.handle.isDirectory(at: appDir) else { continue }
            guard let apps = try? ctx.handle.contentsOfDirectory(at: appDir) else { continue }
            for app in apps where app.name.hasSuffix(".app") {
                let xpcDir = (app.path as NSString).appendingPathComponent("PlugIns")
                guard ctx.handle.isDirectory(at: xpcDir) else { continue }
                guard let plugins = try? ctx.handle.contentsOfDirectory(at: xpcDir) else { continue }
                let xpcs = plugins.filter { $0.name.hasSuffix(".appex") || $0.name.hasSuffix(".xpc") }
                guard !xpcs.isEmpty else { continue }
                let header = ctx.colorize ? ANSI.color(ANSI.cyan, app.name) : app.name
                out += "\(header)\n"
                for xpc in xpcs.sorted(by: { $0.name < $1.name }) {
                    out += "  \(xpc.name)\n"
                    total += 1
                }
            }
        }

        if total == 0 {
            return .ok("no XPC services found (needs filesystem access)\n")
        }
        out += "\n\(total) service\(total == 1 ? "" : "s")\n"
        return .ok(out)
    }

    private static func xpcForApp(bundleID: String, ctx: CommandContext) -> CommandResult {
        var appPaths: [String] = []
        if ctx.handle.isDirectory(at: "/Applications") {
            if let apps = try? ctx.handle.contentsOfDirectory(at: "/Applications") {
                for app in apps where app.name.hasSuffix(".app") {
                    let infoPath = (app.path as NSString).appendingPathComponent("Info.plist")
                    if let data = try? ctx.handle.readFile(at: infoPath),
                       let parsed = try? PlistHelper.parse(data),
                       let plist = parsed as? [String: Any],
                       let bid = plist["CFBundleIdentifier"] as? String,
                       bid.localizedCaseInsensitiveContains(bundleID) {
                        appPaths.append(app.path)
                    }
                }
            }
        }

        let bundleDirs = ["/var/mobile/Containers/Bundle/Application"]
        for dir in bundleDirs {
            guard ctx.handle.isDirectory(at: dir) else { continue }
            guard let uuids = try? ctx.handle.contentsOfDirectory(at: dir) else { continue }
            for uuid in uuids where uuid.isDirectory {
                if let apps = try? ctx.handle.contentsOfDirectory(at: uuid.path) {
                    for app in apps where app.name.hasSuffix(".app") {
                        let infoPath = (app.path as NSString).appendingPathComponent("Info.plist")
                        if let data = try? ctx.handle.readFile(at: infoPath),
                           let parsed = try? PlistHelper.parse(data),
                           let plist = parsed as? [String: Any],
                           let bid = plist["CFBundleIdentifier"] as? String,
                           bid.localizedCaseInsensitiveContains(bundleID) {
                            appPaths.append(app.path)
                        }
                    }
                }
            }
        }

        var out = ""
        var total = 0

        for appPath in appPaths {
            let pluginsDir = (appPath as NSString).appendingPathComponent("PlugIns")
            guard ctx.handle.isDirectory(at: pluginsDir) else { continue }
            guard let plugins = try? ctx.handle.contentsOfDirectory(at: pluginsDir) else { continue }
            let xpcs = plugins.filter { $0.name.hasSuffix(".appex") || $0.name.hasSuffix(".xpc") }
            guard !xpcs.isEmpty else { continue }
            let header = ctx.colorize ? ANSI.color(ANSI.cyan, PathUtil.basename(appPath)) : PathUtil.basename(appPath)
            out += "\(header)\n"
            for xpc in xpcs.sorted(by: { $0.name < $1.name }) {
                out += "  \(xpc.name)\n"
                total += 1
            }
        }

        if total == 0 {
            return .ok("no XPC services found for \(bundleID)\n")
        }
        return .ok(out)
    }

    static func frameworks(_ ctx: CommandContext) -> CommandResult {
        let (flags, positionals) = ctx.partition()
        let privateOnly = flags.contains("--private")
        let filter = positionals.first

        var dirs: [String] = []
        if privateOnly {
            dirs = ["/System/Library/PrivateFrameworks"]
        } else {
            dirs = ["/System/Library/Frameworks", "/System/Library/PrivateFrameworks"]
        }

        var out = ""
        var total = 0

        for dir in dirs {
            guard ctx.handle.isDirectory(at: dir) else { continue }
            guard let items = try? ctx.handle.contentsOfDirectory(at: dir) else { continue }
            var fws = items.filter { $0.name.hasSuffix(".framework") }
            if let f = filter {
                fws = fws.filter { $0.name.localizedCaseInsensitiveContains(f) }
            }
            fws.sort { $0.name < $1.name }
            guard !fws.isEmpty else { continue }

            let isPrivate = dir.contains("Private")
            let label = isPrivate ? "PrivateFrameworks" : "Frameworks"
            let header = ctx.colorize ? ANSI.color(ANSI.bold + ANSI.cyan, label) : label
            out += "\(header)\n"

            for fw in fws {
                let name = fw.name.replacingOccurrences(of: ".framework", with: "")
                let colorName = ctx.colorize ? ANSI.color(ANSI.green, name) : name
                out += "  \(colorName)\n"
                total += 1
            }
        }

        if total == 0 {
            return .ok("no frameworks found (needs filesystem access)\n")
        }
        out += "\n\(total) framework\(total == 1 ? "" : "s")\n"
        return .ok(out)
    }
}
