import Foundation

enum FileItemType {
    case directory
    case regular
    case symlink
    case executable
    case socket
    case fifo
    case blockDevice
    case characterDevice
    case unknown

    var lsTypeChar: Character {
        switch self {
        case .directory:       return "d"
        case .symlink:         return "l"
        case .socket:          return "s"
        case .fifo:            return "p"
        case .blockDevice:     return "b"
        case .characterDevice: return "c"
        default:               return "-"
        }
    }

    var indicator: String {
        switch self {
        case .directory:  return "/"
        case .symlink:    return "@"
        case .executable: return "*"
        case .socket:     return "="
        case .fifo:       return "|"
        default:          return ""
        }
    }
}

struct FileItem {
    let name: String
    let path: String
    let type: FileItemType
    let size: Int64
    let modificationDate: Date?
    let posixPermissions: Int16
    let symlinkDestination: String?

    var isDirectory: Bool { type == .directory }
    var isSymlink: Bool { type == .symlink }
    var isHidden: Bool { name.hasPrefix(".") }
}
