import Foundation

enum ANSI {
    static let esc = "\u{001B}["
    static let reset = esc + "0m"
    static let bold = esc + "1m"
    static let dim = esc + "2m"

    static let black = esc + "30m"
    static let red = esc + "31m"
    static let green = esc + "32m"
    static let yellow = esc + "33m"
    static let blue = esc + "34m"
    static let magenta = esc + "35m"
    static let cyan = esc + "36m"
    static let white = esc + "37m"
    static let gray = esc + "90m"

    static func color(_ code: String, _ text: String) -> String {
        code + text + reset
    }

    static func colorize(_ name: String, type: FileItemType) -> String {
        switch type {
        case .directory:       return color(bold + blue, name)
        case .executable:      return color(green, name)
        case .symlink:         return color(cyan, name)
        case .socket, .fifo:   return color(magenta, name)
        case .blockDevice, .characterDevice: return color(yellow, name)
        default:               return name
        }
    }

    static func strip(_ s: String) -> String {
        guard s.contains("\u{001B}[") else { return s }
        var result = ""
        result.reserveCapacity(s.count)
        var i = s.startIndex
        while i < s.endIndex {
            if s[i] == "\u{001B}", s.index(after: i) < s.endIndex,
               s[s.index(after: i)] == "[" {
                var j = s.index(i, offsetBy: 2)
                while j < s.endIndex && !s[j].isLetter { j = s.index(after: j) }
                if j < s.endIndex { j = s.index(after: j) }
                i = j
            } else {
                result.append(s[i])
                i = s.index(after: i)
            }
        }
        return result
    }
}
