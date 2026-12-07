import Foundation

enum PlistHelper {

    enum PlistError: LocalizedError {
        case notAPlist(String)
        case keyPathNotFound(String)
        case serializationFailed

        var errorDescription: String? {
            switch self {
            case .notAPlist(let p):       return "not a valid plist: \(p)"
            case .keyPathNotFound(let k): return "key path not found: \(k)"
            case .serializationFailed:    return "failed to serialize plist"
            }
        }
    }

    static func parse(_ data: Data) throws -> Any {
        var format = PropertyListSerialization.PropertyListFormat.xml
        do {
            return try PropertyListSerialization.propertyList(
                from: data, options: [], format: &format)
        } catch {
            throw PlistError.notAPlist(error.localizedDescription)
        }
    }

    static func prettyXML(_ object: Any) throws -> String {
        let data = try PropertyListSerialization.data(
            fromPropertyList: object, format: .xml, options: 0)
        guard let string = String(data: data, encoding: .utf8) else {
            throw PlistError.serializationFailed
        }
        return string
    }

    static func binaryData(_ object: Any) throws -> Data {
        try PropertyListSerialization.data(
            fromPropertyList: object, format: .binary, options: 0)
    }

    static func xmlData(_ object: Any) throws -> Data {
        try PropertyListSerialization.data(
            fromPropertyList: object, format: .xml, options: 0)
    }

    static func describe(_ object: Any, indent: Int = 0) -> String {
        let pad = String(repeating: "  ", count: indent)
        switch object {
        case let dict as [String: Any]:
            if dict.isEmpty { return "{}" }
            var lines: [String] = ["{"]
            for key in dict.keys.sorted() {
                let value = describe(dict[key]!, indent: indent + 1)
                lines.append("\(pad)  \(key) = \(value)")
            }
            lines.append("\(pad)}")
            return lines.joined(separator: "\n")
        case let array as [Any]:
            if array.isEmpty { return "()" }
            var lines: [String] = ["("]
            for (i, value) in array.enumerated() {
                lines.append("\(pad)  [\(i)] = \(describe(value, indent: indent + 1))")
            }
            lines.append("\(pad))")
            return lines.joined(separator: "\n")
        case let data as Data:
            return "<\(data.count) bytes>"
        case let date as Date:
            return "\(date)"
        case let bool as Bool where object is Bool:
            return bool ? "true" : "false"
        case let number as NSNumber:
            return number.stringValue
        case let string as String:
            return "\"\(string)\""
        default:
            return "\(object)"
        }
    }

    static func setValue(_ value: Any?, forKey key: String, in object: Any) throws -> Any {
        guard var dict = object as? [String: Any] else {
            throw PlistError.notAPlist("root is not a dictionary")
        }
        if let value {
            dict[key] = value
        } else {
            dict.removeValue(forKey: key)
        }
        return dict
    }
}
