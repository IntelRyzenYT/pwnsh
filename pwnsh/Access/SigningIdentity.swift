import Foundation

enum SigningIdentity {

    static func codeSigningIdentifier() -> String? {
        guard let path = Bundle.main.executablePath,
              let data = try? Data(contentsOf: URL(fileURLWithPath: path)) else {
            return nil
        }
        return data.withUnsafeBytes { raw -> String? in
            guard let base = raw.baseAddress else { return nil }
            return parseMachO(base: base, size: raw.count)
        }
    }

    static func entitlements(ofBinaryAt path: String) -> String? {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)) else {
            return nil
        }
        return data.withUnsafeBytes { raw -> String? in
            guard let base = raw.baseAddress else { return nil }
            guard let sigOffset = codeSignatureOffset(base: base, size: raw.count) else {
                return nil
            }
            return extractEntitlements(base: base, size: raw.count, offset: sigOffset)
        }
    }

    static func ownEntitlements() -> String? {
        guard let path = Bundle.main.executablePath else { return nil }
        return entitlements(ofBinaryAt: path)
    }

    static func resolveAppGroup() -> String? {
        if let group = appGroupFromProvisioningProfile() { return group }
        if let group = appGroupFromBinaryEntitlements() { return group }
        return nil
    }

    private static func appGroupFromProvisioningProfile() -> String? {
        guard let path = Bundle.main.path(forResource: "embedded", ofType: "mobileprovision"),
              let data = try? Data(contentsOf: URL(fileURLWithPath: path)) else {
            return nil
        }
        guard let xmlStart = data.range(of: Data("<?xml".utf8)),
              let xmlEnd = data.range(of: Data("</plist>".utf8)) else {
            return nil
        }
        let plistData = data[xmlStart.lowerBound..<xmlEnd.upperBound]
        guard let plist = try? PropertyListSerialization.propertyList(
                from: Data(plistData), format: nil) as? [String: Any],
              let ents = plist["Entitlements"] as? [String: Any],
              let groups = ents["com.apple.security.application-groups"] as? [String],
              let group = groups.first else {
            return nil
        }
        return group
    }

    private static func appGroupFromBinaryEntitlements() -> String? {
        guard let xml = ownEntitlements(),
              let data = xml.data(using: .utf8),
              let plist = try? PropertyListSerialization.propertyList(
                from: data, format: nil) as? [String: Any],
              let groups = plist["com.apple.security.application-groups"] as? [String],
              let group = groups.first else {
            return nil
        }
        return group
    }

    private static func parseMachO(base: UnsafeRawPointer, size: Int) -> String? {
        guard let offset = codeSignatureOffset(base: base, size: size) else { return nil }
        return parseCodeSignature(base: base, size: size, offset: offset)
    }

    private static func codeSignatureOffset(base: UnsafeRawPointer, size: Int) -> Int? {
        var cursor = base
        let magic = cursor.load(as: UInt32.self)

        let is64: Bool
        switch magic {
        case 0xfeedfacf, 0xcffaedfe: is64 = true
        case 0xfeedface, 0xcefaedfe: is64 = false
        default: return nil
        }

        let headerSize = is64 ? 32 : 28
        guard size > headerSize else { return nil }

        let ncmds = cursor.load(fromByteOffset: 16, as: UInt32.self)
        cursor = cursor.advanced(by: headerSize)

        let LC_CODE_SIGNATURE: UInt32 = 0x1d
        var remaining = Int(ncmds)
        while remaining > 0 {
            let cmd = cursor.load(as: UInt32.self)
            let cmdsize = cursor.load(fromByteOffset: 4, as: UInt32.self)
            guard cmdsize >= 8 else { return nil }
            if cmd == LC_CODE_SIGNATURE {
                return Int(cursor.load(fromByteOffset: 8, as: UInt32.self))
            }
            cursor = cursor.advanced(by: Int(cmdsize))
            remaining -= 1
        }
        return nil
    }

    private static func parseCodeSignature(
        base: UnsafeRawPointer, size: Int, offset: Int) -> String? {

        guard offset + 12 <= size else { return nil }
        let sb = base.advanced(by: offset)

        let count = UInt32(bigEndian: sb.load(fromByteOffset: 8, as: UInt32.self))
        var idx = 0
        let CSSLOT_CODEDIRECTORY: UInt32 = 0

        while idx < Int(count) {
            let indexBase = offset + 12 + idx * 8
            guard indexBase + 8 <= size else { return nil }
            let type = UInt32(bigEndian:
                base.load(fromByteOffset: indexBase, as: UInt32.self))
            let blobOffset = UInt32(bigEndian:
                base.load(fromByteOffset: indexBase + 4, as: UInt32.self))

            if type == CSSLOT_CODEDIRECTORY {
                let cdStart = offset + Int(blobOffset)
                guard cdStart + 24 <= size else { return nil }
                let identOffset = UInt32(bigEndian:
                    base.load(fromByteOffset: cdStart + 20, as: UInt32.self))
                let identStart = cdStart + Int(identOffset)
                guard identStart < size else { return nil }
                return readCString(base: base, start: identStart, limit: size)
            }
            idx += 1
        }
        return nil
    }

    private static func extractEntitlements(
        base: UnsafeRawPointer, size: Int, offset: Int) -> String? {

        guard offset + 12 <= size else { return nil }
        let count = UInt32(bigEndian: base.load(fromByteOffset: offset + 8, as: UInt32.self))

        let CSSLOT_ENTITLEMENTS: UInt32 = 0x5
        let CSMAGIC_EMBEDDED_ENTITLEMENTS: UInt32 = 0xfade7171

        var idx = 0
        while idx < Int(count) {
            let indexBase = offset + 12 + idx * 8
            guard indexBase + 8 <= size else { return nil }
            let type = UInt32(bigEndian: base.load(fromByteOffset: indexBase, as: UInt32.self))
            let blobOffset = UInt32(bigEndian: base.load(fromByteOffset: indexBase + 4, as: UInt32.self))

            if type == CSSLOT_ENTITLEMENTS {
                let blobStart = offset + Int(blobOffset)
                guard blobStart + 8 <= size else { return nil }
                let magic = UInt32(bigEndian: base.load(fromByteOffset: blobStart, as: UInt32.self))
                let length = UInt32(bigEndian: base.load(fromByteOffset: blobStart + 4, as: UInt32.self))
                guard magic == CSMAGIC_EMBEDDED_ENTITLEMENTS else { return nil }
                let payloadStart = blobStart + 8
                let payloadLen = Int(length) - 8
                guard payloadLen > 0, payloadStart + payloadLen <= size else { return nil }
                var bytes = [UInt8](repeating: 0, count: payloadLen)
                for i in 0..<payloadLen {
                    bytes[i] = base.load(fromByteOffset: payloadStart + i, as: UInt8.self)
                }
                return String(decoding: bytes, as: UTF8.self)
            }
            idx += 1
        }
        return nil
    }

    private static func readCString(
        base: UnsafeRawPointer, start: Int, limit: Int) -> String? {
        var bytes: [UInt8] = []
        var i = start
        while i < limit {
            let byte = base.load(fromByteOffset: i, as: UInt8.self)
            if byte == 0 { break }
            bytes.append(byte)
            i += 1
            if bytes.count > 1024 { break }
        }
        return bytes.isEmpty ? nil : String(decoding: bytes, as: UTF8.self)
    }
}
