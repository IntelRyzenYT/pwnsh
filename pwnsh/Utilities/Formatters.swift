import Foundation

enum Formatters {

    static func humanSize(_ bytes: Int64) -> String {
        let units = ["B", "K", "M", "G", "T", "P"]
        var value = Double(bytes)
        var unit = 0
        while value >= 1024 && unit < units.count - 1 {
            value /= 1024
            unit += 1
        }
        if unit == 0 {
            return "\(bytes)B"
        }
        if value >= 10 || value.rounded() == value {
            return "\(Int(value.rounded()))\(units[unit])"
        }
        return String(format: "%.1f%@", value, units[unit])
    }

    static func plainSize(_ bytes: Int64) -> String {
        "\(bytes)"
    }

    static func permissionString(type: FileItemType, mode: Int16) -> String {
        var result = String(type.lsTypeChar)
        let bits = Int(mode)
        let triples = [
            (bits & 0o400, bits & 0o200, bits & 0o100, bits & 0o4000),
            (bits & 0o040, bits & 0o020, bits & 0o010, bits & 0o2000),
            (bits & 0o004, bits & 0o002, bits & 0o001, bits & 0o1000)
        ]
        for (idx, (r, w, x, special)) in triples.enumerated() {
            result.append(r != 0 ? "r" : "-")
            result.append(w != 0 ? "w" : "-")
            if special != 0 {
                let specialChar: Character = idx == 2 ? "t" : "s"
                result.append(x != 0 ? specialChar : Character(specialChar.uppercased()))
            } else {
                result.append(x != 0 ? "x" : "-")
            }
        }
        return result
    }

    private static let lsDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "MMM d HH:mm"
        return f
    }()

    private static let lsOldDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "MMM d  yyyy"
        return f
    }()

    private static let statDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss.SSSSSSSSS Z"
        return f
    }()

    static func lsDate(_ date: Date?) -> String {
        guard let date else { return "            " }
        let sixMonths: TimeInterval = 60 * 60 * 24 * 182
        if abs(date.timeIntervalSinceNow) > sixMonths {
            return lsOldDateFormatter.string(from: date)
        }
        return lsDateFormatter.string(from: date)
    }

    static func statDate(_ date: Date?) -> String {
        guard let date else { return "-" }
        return statDateFormatter.string(from: date)
    }

    static func pad(_ s: String, _ width: Int) -> String {
        s.count >= width ? s : s + String(repeating: " ", count: width - s.count)
    }

    static func lpad(_ s: String, _ width: Int) -> String {
        s.count >= width ? s : String(repeating: " ", count: width - s.count) + s
    }
}
