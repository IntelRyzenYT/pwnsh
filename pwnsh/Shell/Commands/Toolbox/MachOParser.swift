import Foundation

struct MachOInfo {
    let cpuType: UInt32
    let cpuSubtype: UInt32
    let fileType: UInt32
    let is64Bit: Bool
    let loadCommands: [LoadCommand]
    let entitlementsXML: String?
    let codeSigningFlags: UInt32?
    let codeSigningIdentifier: String?
    let minOSVersion: String?
}

struct LoadCommand {
    let cmd: UInt32
    let name: String
    let detail: String?
}

struct LinkedDylib {
    let name: String
    let currentVersion: String
    let compatVersion: String
}

enum MachOParser {

    static func parse(data: Data) -> MachOInfo? {
        data.withUnsafeBytes { raw -> MachOInfo? in
            guard let base = raw.baseAddress, raw.count >= 28 else { return nil }
            let magic = base.load(as: UInt32.self)

            let offset: Int
            let is64: Bool

            switch magic {
            case 0xfeedfacf:
                is64 = true; offset = 0
            case 0xcffaedfe:
                is64 = true; offset = 0
            case 0xfeedface:
                is64 = false; offset = 0
            case 0xcefaedfe:
                is64 = false; offset = 0
            case 0xbebafeca, 0xcafebabe:
                return parseFatBinary(base: base, size: raw.count)
            default:
                return nil
            }

            return parseThin(base: base.advanced(by: offset), size: raw.count - offset, is64: is64)
        }
    }

    private static func parseFatBinary(base: UnsafeRawPointer, size: Int) -> MachOInfo? {
        guard size >= 8 else { return nil }
        let nfat = UInt32(bigEndian: base.load(fromByteOffset: 4, as: UInt32.self))
        guard nfat > 0 else { return nil }

        var bestOffset: UInt32 = 0
        var bestSize: UInt32 = 0
        for i in 0..<Int(min(nfat, 16)) {
            let entryBase = 8 + i * 20
            guard entryBase + 20 <= size else { break }
            let cputype = UInt32(bigEndian: base.load(fromByteOffset: entryBase, as: UInt32.self))
            let sliceOffset = UInt32(bigEndian: base.load(fromByteOffset: entryBase + 8, as: UInt32.self))
            let sliceSize = UInt32(bigEndian: base.load(fromByteOffset: entryBase + 12, as: UInt32.self))
            if cputype == 0x0100000c {
                bestOffset = sliceOffset; bestSize = sliceSize; break
            }
            if bestOffset == 0 { bestOffset = sliceOffset; bestSize = sliceSize }
        }
        guard bestOffset > 0, Int(bestOffset + bestSize) <= size else { return nil }
        let sliceBase = base.advanced(by: Int(bestOffset))
        let sliceMagic = sliceBase.load(as: UInt32.self)
        let is64 = sliceMagic == 0xfeedfacf || sliceMagic == 0xcffaedfe
        return parseThin(base: sliceBase, size: Int(bestSize), is64: is64)
    }

    private static func parseThin(base: UnsafeRawPointer, size: Int, is64: Bool) -> MachOInfo? {
        let headerSize = is64 ? 32 : 28
        guard size >= headerSize else { return nil }

        let cpuType = base.load(fromByteOffset: 4, as: UInt32.self)
        let cpuSubtype = base.load(fromByteOffset: 8, as: UInt32.self)
        let fileType = base.load(fromByteOffset: 12, as: UInt32.self)
        let ncmds = base.load(fromByteOffset: 16, as: UInt32.self)

        var cursor = headerSize
        var loadCommands: [LoadCommand] = []
        var dylibs: [LinkedDylib] = []
        var entitlements: String?
        var csFlags: UInt32?
        var csIdentifier: String?
        var minOS: String?
        var codeSignOffset: Int?
        var codeSignSize: Int?

        for _ in 0..<ncmds {
            guard cursor + 8 <= size else { break }
            let cmd = base.advanced(by: cursor).load(as: UInt32.self)
            let cmdsize = Int(base.advanced(by: cursor).load(fromByteOffset: 4, as: UInt32.self))
            guard cmdsize >= 8, cursor + cmdsize <= size else { break }

            let lc = loadCommandInfo(cmd: cmd, base: base, cursor: cursor, cmdsize: cmdsize, is64: is64, size: size)
            loadCommands.append(lc.command)

            if let d = lc.dylib { dylibs.append(d) }
            if let v = lc.minOS { minOS = v }

            if cmd == 0x1d {
                codeSignOffset = Int(base.advanced(by: cursor).load(fromByteOffset: 8, as: UInt32.self))
                codeSignSize = Int(base.advanced(by: cursor).load(fromByteOffset: 12, as: UInt32.self))
            }

            cursor += cmdsize
        }

        if let csOff = codeSignOffset, let csLen = codeSignSize, csOff + csLen <= size {
            let sigResult = parseCodeSignature(base: base, size: size, offset: csOff)
            entitlements = sigResult.entitlements
            csFlags = sigResult.flags
            csIdentifier = sigResult.identifier
        }

        return MachOInfo(
            cpuType: cpuType,
            cpuSubtype: cpuSubtype,
            fileType: fileType,
            is64Bit: is64,
            loadCommands: loadCommands,
            entitlementsXML: entitlements,
            codeSigningFlags: csFlags,
            codeSigningIdentifier: csIdentifier,
            minOSVersion: minOS
        )
    }

    private struct LCResult {
        let command: LoadCommand
        let dylib: LinkedDylib?
        let minOS: String?
    }

    private static func loadCommandInfo(cmd: UInt32, base: UnsafeRawPointer,
                                        cursor: Int, cmdsize: Int, is64: Bool,
                                        size: Int) -> LCResult {
        let name = lcName(cmd)
        var detail: String?
        var dylib: LinkedDylib?
        var minOS: String?

        switch cmd {
        case 0x0c, 0x0d, 0x18, 0x8000001c, 0x8000001d:
            if cmdsize >= 24 {
                let nameOffset = Int(base.advanced(by: cursor).load(fromByteOffset: 8, as: UInt32.self))
                if cursor + nameOffset < size {
                    let str = readCString(base: base, start: cursor + nameOffset, limit: min(cursor + cmdsize, size))
                    let curVer = base.advanced(by: cursor).load(fromByteOffset: 16, as: UInt32.self)
                    let compatVer = base.advanced(by: cursor).load(fromByteOffset: 12, as: UInt32.self)
                    detail = str
                    dylib = LinkedDylib(name: str ?? "?",
                                        currentVersion: versionString(curVer),
                                        compatVersion: versionString(compatVer))
                }
            }

        case 0x24, 0x25:
            if cmdsize >= 16 {
                let ver = base.advanced(by: cursor).load(fromByteOffset: 8, as: UInt32.self)
                let sdk = base.advanced(by: cursor).load(fromByteOffset: 12, as: UInt32.self)
                let vStr = versionString(ver)
                let sStr = versionString(sdk)
                detail = "version \(vStr), sdk \(sStr)"
                minOS = vStr
            }

        case 0x32:
            if cmdsize >= 24 {
                let platform = base.advanced(by: cursor).load(fromByteOffset: 8, as: UInt32.self)
                let minos = base.advanced(by: cursor).load(fromByteOffset: 12, as: UInt32.self)
                let sdk = base.advanced(by: cursor).load(fromByteOffset: 16, as: UInt32.self)
                let pName = platformName(platform)
                let vStr = versionString(minos)
                let sStr = versionString(sdk)
                detail = "\(pName), min \(vStr), sdk \(sStr)"
                minOS = vStr
            }

        case 0x0e:
            if cmdsize >= 12 {
                let nameOffset = Int(base.advanced(by: cursor).load(fromByteOffset: 8, as: UInt32.self))
                if cursor + nameOffset < size {
                    detail = readCString(base: base, start: cursor + nameOffset, limit: min(cursor + cmdsize, size))
                }
            }

        case 0x26:
            break

        case 0x1d:
            if cmdsize >= 16 {
                let off = base.advanced(by: cursor).load(fromByteOffset: 8, as: UInt32.self)
                let sz = base.advanced(by: cursor).load(fromByteOffset: 12, as: UInt32.self)
                detail = "offset \(off), size \(sz)"
            }

        default:
            break
        }

        return LCResult(
            command: LoadCommand(cmd: cmd, name: name, detail: detail),
            dylib: dylib, minOS: minOS
        )
    }

    // codesignature blob parsing
    private struct CodeSigResult {
        let entitlements: String?
        let flags: UInt32?
        let identifier: String?
    }

    private static func parseCodeSignature(base: UnsafeRawPointer, size: Int, offset: Int) -> CodeSigResult {
        guard offset + 12 <= size else { return CodeSigResult(entitlements: nil, flags: nil, identifier: nil) }

        let count = UInt32(bigEndian: base.load(fromByteOffset: offset + 8, as: UInt32.self))

        var entitlements: String?
        var flags: UInt32?
        var identifier: String?

        for idx in 0..<Int(count) {
            let indexBase = offset + 12 + idx * 8
            guard indexBase + 8 <= size else { break }
            let type = UInt32(bigEndian: base.load(fromByteOffset: indexBase, as: UInt32.self))
            let blobOffset = UInt32(bigEndian: base.load(fromByteOffset: indexBase + 4, as: UInt32.self))

            let blobStart = offset + Int(blobOffset)

            if type == 0 {
                guard blobStart + 44 <= size else { continue }
                flags = UInt32(bigEndian: base.load(fromByteOffset: blobStart + 12, as: UInt32.self))
                let identOffset = UInt32(bigEndian: base.load(fromByteOffset: blobStart + 20, as: UInt32.self))
                let identStart = blobStart + Int(identOffset)
                if identStart < size {
                    identifier = readCString(base: base, start: identStart, limit: size)
                }
            }

            if type == 5 {
                guard blobStart + 8 <= size else { continue }
                let magic = UInt32(bigEndian: base.load(fromByteOffset: blobStart, as: UInt32.self))
                let length = UInt32(bigEndian: base.load(fromByteOffset: blobStart + 4, as: UInt32.self))
                guard magic == 0xfade7171 else { continue }
                let payloadStart = blobStart + 8
                let payloadLen = Int(length) - 8
                guard payloadLen > 0, payloadStart + payloadLen <= size else { continue }
                var bytes = [UInt8](repeating: 0, count: payloadLen)
                for i in 0..<payloadLen {
                    bytes[i] = base.load(fromByteOffset: payloadStart + i, as: UInt8.self)
                }
                entitlements = String(decoding: bytes, as: UTF8.self)
            }
        }

        return CodeSigResult(entitlements: entitlements, flags: flags, identifier: identifier)
    }

    static func linkedDylibs(data: Data) -> [LinkedDylib] {
        guard let info = parse(data: data) else { return [] }
        var result: [LinkedDylib] = []
        for lc in info.loadCommands {
            if let detail = lc.detail,
               [0x0c, 0x0d, 0x18, 0x8000001c, 0x8000001d].contains(lc.cmd) {
                result.append(LinkedDylib(name: detail, currentVersion: "", compatVersion: ""))
            }
        }
        return result
    }

    static func readCString(base: UnsafeRawPointer, start: Int, limit: Int) -> String? {
        var bytes: [UInt8] = []
        var i = start
        while i < limit {
            let byte = base.load(fromByteOffset: i, as: UInt8.self)
            if byte == 0 { break }
            bytes.append(byte)
            i += 1
            if bytes.count > 2048 { break }
        }
        return bytes.isEmpty ? nil : String(decoding: bytes, as: UTF8.self)
    }

    static func versionString(_ packed: UInt32) -> String {
        let major = (packed >> 16) & 0xFFFF
        let minor = (packed >> 8) & 0xFF
        let patch = packed & 0xFF
        if patch == 0 { return "\(major).\(minor)" }
        return "\(major).\(minor).\(patch)"
    }

    static func lcName(_ cmd: UInt32) -> String {
        switch cmd {
        case 0x01: return "LC_SEGMENT"
        case 0x02: return "LC_SYMTAB"
        case 0x04: return "LC_THREAD"
        case 0x05: return "LC_UNIXTHREAD"
        case 0x0b: return "LC_DYSYMTAB"
        case 0x0c: return "LC_LOAD_DYLIB"
        case 0x0d: return "LC_ID_DYLIB"
        case 0x0e: return "LC_LOAD_DYLINKER"
        case 0x0f: return "LC_ID_DYLINKER"
        case 0x11: return "LC_DYLD_INFO"
        case 0x16: return "LC_TWOLEVEL_HINTS"
        case 0x19: return "LC_SEGMENT_64"
        case 0x1a: return "LC_ROUTINES_64"
        case 0x1d: return "LC_CODE_SIGNATURE"
        case 0x1e: return "LC_SEGMENT_SPLIT_INFO"
        case 0x22: return "LC_DYLD_INFO_ONLY"
        case 0x24: return "LC_VERSION_MIN_IPHONEOS"
        case 0x25: return "LC_VERSION_MIN_MACOSX"
        case 0x26: return "LC_FUNCTION_STARTS"
        case 0x29: return "LC_DATA_IN_CODE"
        case 0x2a: return "LC_SOURCE_VERSION"
        case 0x2b: return "LC_DYLIB_CODE_SIGN_DRS"
        case 0x2e: return "LC_LINKER_OPTIMIZATION_HINT"
        case 0x32: return "LC_BUILD_VERSION"
        case 0x80000018: return "LC_LOAD_WEAK_DYLIB"
        case 0x8000001c: return "LC_REEXPORT_DYLIB"
        case 0x8000001d: return "LC_LAZY_LOAD_DYLIB"
        case 0x80000022: return "LC_DYLD_INFO_ONLY"
        case 0x80000028: return "LC_MAIN"
        case 0x80000033: return "LC_DYLD_EXPORTS_TRIE"
        case 0x80000034: return "LC_DYLD_CHAINED_FIXUPS"
        case 0x80000035: return "LC_FILESET_ENTRY"
        default: return String(format: "LC_0x%X", cmd)
        }
    }

    private static func platformName(_ p: UInt32) -> String {
        switch p {
        case 1: return "macOS"
        case 2: return "iOS"
        case 3: return "tvOS"
        case 4: return "watchOS"
        case 5: return "bridgeOS"
        case 6: return "macCatalyst"
        case 7: return "iOSSimulator"
        case 8: return "tvOSSimulator"
        case 9: return "watchOSSimulator"
        case 10: return "driverKit"
        case 11: return "visionOS"
        default: return "platform(\(p))"
        }
    }

    static func cpuTypeName(_ cpuType: UInt32) -> String {
        switch cpuType {
        case 12: return "arm"
        case 0x0100000c: return "arm64"
        case 0x0100000d: return "arm64_32"
        case 7: return "x86"
        case 0x01000007: return "x86_64"
        default: return "cpu(\(cpuType))"
        }
    }

    static func fileTypeName(_ ft: UInt32) -> String {
        switch ft {
        case 1: return "MH_OBJECT"
        case 2: return "MH_EXECUTE"
        case 3: return "MH_FVMLIB"
        case 4: return "MH_CORE"
        case 5: return "MH_PRELOAD"
        case 6: return "MH_DYLIB"
        case 7: return "MH_DYLINKER"
        case 8: return "MH_BUNDLE"
        case 9: return "MH_DYLIB_STUB"
        case 10: return "MH_DSYM"
        case 11: return "MH_KEXT_BUNDLE"
        case 12: return "MH_FILESET"
        default: return "MH_\(ft)"
        }
    }

    static func csFlagNames(_ flags: UInt32) -> String {
        var parts: [String] = []
        if flags & 0x0001 != 0 { parts.append("VALID") }
        if flags & 0x0002 != 0 { parts.append("ADHOC") }
        if flags & 0x0004 != 0 { parts.append("GET_TASK_ALLOW") }
        if flags & 0x0008 != 0 { parts.append("INSTALLER") }
        if flags & 0x0100 != 0 { parts.append("HARD") }
        if flags & 0x0200 != 0 { parts.append("KILL") }
        if flags & 0x0400 != 0 { parts.append("CHECK_EXPIRATION") }
        if flags & 0x0800 != 0 { parts.append("RESTRICT") }
        if flags & 0x1000 != 0 { parts.append("ENFORCEMENT") }
        if flags & 0x2000 != 0 { parts.append("REQUIRE_LV") }
        if flags & 0x4000 != 0 { parts.append("ENTITLEMENTS_VALIDATED") }
        if flags & 0x10000 != 0 { parts.append("RUNTIME") }
        if flags & 0x20000 != 0 { parts.append("LINKER_SIGNED") }
        return parts.isEmpty ? "0x\(String(flags, radix: 16))" : parts.joined(separator: " | ")
    }
}
