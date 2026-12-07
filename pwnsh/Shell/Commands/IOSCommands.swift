import Foundation

enum IOSCommands {

    static let all: [Command] = [
        ShellCommand(name: "plist", summary: "read/edit plist files (plist [get|set|del] ...)", handler: plist),
        ShellCommand(name: "entitlements", summary: "dump a binary's entitlements", handler: entitlements),
        ShellCommand(name: "containers", summary: "list app containers with bundle IDs", handler: containers),
        ShellCommand(name: "gestalt", summary: "read MobileGestalt keys", handler: gestalt)
    ]

    static func plist(_ ctx: CommandContext) -> CommandResult {
        let args = ctx.operands
        guard let first = args.first else {
            return .error("plist: usage: plist <file> | plist get <key> <file> | " +
                          "plist set <key> <value> <file> | plist del <key> <file>")
        }

        switch first {
        case "get":
            guard args.count >= 3 else { return .error("plist get: usage: plist get <key> <file>") }
            return plistGet(key: args[1], file: ctx.resolve(args[2]), ctx: ctx)
        case "set":
            guard args.count >= 4 else { return .error("plist set: usage: plist set <key> <value> <file>") }
            return plistSet(key: args[1], value: args[2], file: ctx.resolve(args[3]), ctx: ctx)
        case "del":
            guard args.count >= 3 else { return .error("plist del: usage: plist del <key> <file>") }
            return plistDel(key: args[1], file: ctx.resolve(args[2]), ctx: ctx)
        default:
            return plistRead(file: ctx.resolve(first), ctx: ctx)
        }
    }

    private static func plistRead(file: String, ctx: CommandContext) -> CommandResult {
        do {
            let data = try ctx.handle.readFile(at: file)
            let object = try PlistHelper.parse(data)
            return .ok(try PlistHelper.prettyXML(object))
        } catch {
            return .error("plist: \(error.localizedDescription)")
        }
    }

    private static func plistGet(key: String, file: String, ctx: CommandContext) -> CommandResult {
        do {
            let data = try ctx.handle.readFile(at: file)
            guard let dict = try PlistHelper.parse(data) as? [String: Any] else {
                return .error("plist: root is not a dictionary")
            }
            guard let value = dict[key] else {
                return .error("plist: key not found: \(key)")
            }
            return .ok(PlistHelper.describe(value) + "\n")
        } catch {
            return .error("plist: \(error.localizedDescription)")
        }
    }

    private static func plistSet(key: String, value: String, file: String, ctx: CommandContext) -> CommandResult {
        do {
            let data = try ctx.handle.readFile(at: file)
            let object = try PlistHelper.parse(data)
            let coerced = coerce(value)
            let updated = try PlistHelper.setValue(coerced, forKey: key, in: object)
            let out = try PlistHelper.xmlData(updated)
            try ctx.handle.writeFile(at: file, data: out)
            return .ok("set \(key) = \(value)\n")
        } catch {
            return .error("plist: \(error.localizedDescription)")
        }
    }

    private static func plistDel(key: String, file: String, ctx: CommandContext) -> CommandResult {
        do {
            let data = try ctx.handle.readFile(at: file)
            let object = try PlistHelper.parse(data)
            let updated = try PlistHelper.setValue(nil, forKey: key, in: object)
            let out = try PlistHelper.xmlData(updated)
            try ctx.handle.writeFile(at: file, data: out)
            return .ok("deleted \(key)\n")
        } catch {
            return .error("plist: \(error.localizedDescription)")
        }
    }

    private static func coerce(_ value: String) -> Any {
        if value == "true" || value == "YES" { return true }
        if value == "false" || value == "NO" { return false }
        if let i = Int(value) { return i }
        if let d = Double(value) { return d }
        return value
    }

    static func entitlements(_ ctx: CommandContext) -> CommandResult {
        let (_, positionals) = ctx.partition()
        guard let arg = positionals.first else {
            let path = Bundle.main.executablePath ?? ""
            return dumpEntitlements(path: path, ctx: ctx)
        }

        let resolved = ctx.resolve(arg)
        if ctx.handle.fileExists(at: resolved) {
            return dumpEntitlements(path: resolved, ctx: ctx)
        }

        // try as bundle id
        if let appPath = AppInspectCommands.findAppBundle(bundleID: arg, ctx: ctx) {
            let infoPath = (appPath as NSString).appendingPathComponent("Info.plist")
            if let data = try? ctx.handle.readFile(at: infoPath),
               let parsed = try? PlistHelper.parse(data),
               let plist = parsed as? [String: Any],
               let executable = plist["CFBundleExecutable"] as? String {
                let binPath = (appPath as NSString).appendingPathComponent(executable)
                return dumpEntitlements(path: binPath, ctx: ctx)
            }
        }

        return .error("entitlements: \(arg): not found as file or bundle ID")
    }

    private static func dumpEntitlements(path: String, ctx: CommandContext) -> CommandResult {
        guard !path.isEmpty else { return .error("entitlements: no binary specified") }
        guard ctx.handle.fileExists(at: path) else {
            return .error("entitlements: \(path): No such file or directory")
        }

        if let xml = SigningIdentity.entitlements(ofBinaryAt: path) {
            if let data = xml.data(using: .utf8),
               let object = try? PlistHelper.parse(data),
               let pretty = try? PlistHelper.prettyXML(object) {
                return .ok(pretty)
            }
            return .ok(xml)
        }
        return .error("entitlements: \(PathUtil.basename(path)): no entitlements found")
    }

    static func containers(_ ctx: CommandContext) -> CommandResult {
        let (flags, positionals) = ctx.partition()
        let verbose = Set(flags.flatMap { $0.dropFirst() }).contains("l")

        let enumerator = ContainerEnumerator(handle: ctx.handle)
        var list = enumerator.enumerateAll()

        if let filter = positionals.first {
            list = list.filter { $0.bundleID.localizedCaseInsensitiveContains(filter) }
        }

        guard !list.isEmpty else {
            return .ok("no containers found (needs an active method that can read " +
                       "/var/mobile/Containers)\n")
        }

        var out = ""
        if verbose {
            let idWidth = list.map { $0.bundleID.count }.max() ?? 10
            for c in list {
                let name = ctx.colorize ? ANSI.color(ANSI.green, c.bundleID) : c.bundleID
                out += "\(Formatters.pad(name, idWidth))  "
                out += "[\(c.containerClass.label)]  \(c.path)\n"
            }
        } else {
            for c in list {
                let name = ctx.colorize ? ANSI.color(ANSI.green, c.bundleID) : c.bundleID
                out += "\(name)\t\(c.path)\n"
            }
        }
        out += "\n\(list.count) container\(list.count == 1 ? "" : "s")\n"
        return .ok(out)
    }

    // mobilegestalt via dlopen
    static func gestalt(_ ctx: CommandContext) -> CommandResult {
        let (_, positionals) = ctx.partition()
        guard !positionals.isEmpty else {
            return .ok(defaultGestalt(ctx) + "\n(pass a key name to query it directly)\n")
        }
        var out = ""
        for key in positionals {
            if let value = MobileGestalt.copyAnswer(key) {
                out += "\(key) = \(value)\n"
            } else {
                out += "\(key) = <unavailable>\n"
            }
        }
        return .ok(out)
    }

    private static func defaultGestalt(_ ctx: CommandContext) -> String {
        let keys = [
            "ProductType", "ProductVersion", "BuildVersion", "DeviceName",
            "DeviceColor", "HWModelStr", "SerialNumber", "UniqueDeviceID",
            "CPUArchitecture", "RegionInfo", "DeviceClass"
        ]
        var out = ""
        for key in keys {
            if let value = MobileGestalt.copyAnswer(key) {
                out += "\(Formatters.pad(key, 18)) \(value)\n"
            }
        }
        if out.isEmpty {
            out = "MobileGestalt unavailable on this build.\n"
        }
        return out
    }
}

enum MobileGestalt {
    private typealias MGCopyAnswerFn = @convention(c) (CFString) -> Unmanaged<CFTypeRef>?

    private static let fn: MGCopyAnswerFn? = {
        guard let handle = dlopen("/usr/lib/libMobileGestalt.dylib", RTLD_NOW),
              let sym = dlsym(handle, "MGCopyAnswer") else { return nil }
        return unsafeBitCast(sym, to: MGCopyAnswerFn.self)
    }()

    static func copyAnswer(_ key: String) -> String? {
        guard let fn else { return nil }
        guard let result = fn(key as CFString) else { return nil }
        let value = result.takeRetainedValue()
        if let s = value as? String { return s }
        if let n = value as? NSNumber { return n.stringValue }
        if let b = value as? Bool { return b ? "true" : "false" }
        if let data = value as? Data { return data.map { String(format: "%02x", $0) }.joined() }
        return "\(value)"
    }
}
