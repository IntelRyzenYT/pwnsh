import Foundation

struct ContainerInfo: Identifiable {
    var id: String { "\(bundleID)|\(containerUUID)|\(containerClass.rawValue)" }

    let bundleID: String
    let containerUUID: String
    let path: String
    let containerClass: ContainerClass
    let displayName: String?
}

enum ContainerClass: Int, CaseIterable {
    case appData = 2
    case appGroup = 4
    case pluginKit = 7
    case systemData = 10
    case systemGroup = 12
    case internalDaemon = 13
    case tempData = 15

    var label: String {
        switch self {
        case .appData:        return "App Data"
        case .appGroup:       return "App Group"
        case .pluginKit:      return "PluginKit"
        case .systemData:     return "System Data"
        case .systemGroup:    return "System Group"
        case .internalDaemon: return "Internal Daemon"
        case .tempData:       return "Temp Data"
        }
    }
}
