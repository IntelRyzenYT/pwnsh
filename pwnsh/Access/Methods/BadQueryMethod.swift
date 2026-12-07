import Foundation

struct BadQueryMethod: AccessMethod {
    let id = "bad_query"
    let name = "bad_query"
    let credit = "forcequitOS"
    let sourceURL = "https://github.com/forcequitOS/bad_query"

    let supportedVersions: [ClosedRange<IOSVersion>] = [
        IOSVersion(26, 0, 0)...IOSVersion(26, 6, 1),
        IOSVersion(27, 0, 0)...IOSVersion(27, 0, 0)
    ]

    let requiredEntitlements = ["com.apple.security.application-groups"]
    let accessLevel: AccessLevel = .appContainers

    let mechanism =
        "C-based containermanagerd path resolution; reaches " +
        "Containers/Data/Application, InternalDaemon, PluginKitPlugin and " +
        "Shared/AppGroup (plus Data/System on iOS 27)."

    func activate() throws -> FileHandle {
        let version = IOSVersion.current()
        guard supports(version) else {
            throw AccessError.unsupportedVersion(version)
        }

        guard let group = SigningIdentity.resolveAppGroup() else {
            throw AccessError.activationFailed("no app group found in provisioning profile")
        }
        let isGroup = version.major == 26

        var pathBytes = "/var/mobile".utf8CString.map { Int8($0) }
        var groupBytes = group.utf8CString.map { Int8($0) }

        let handle = bad_query(&pathBytes, false, &groupBytes, isGroup)
        guard handle >= 0 else {
            let msg: String
            switch handle {
            case -1:   msg = "failed to resolve containermanager functions"
            case -2:   msg = "failed to create query"
            case -3:   msg = "query rejected by containermanagerd"
            case -4:   msg = "kernel refused sandbox extension"
            case -5:   msg = "path construction failed"
            case -254: msg = "target path doesn't exist"
            case -255: msg = "invalid path"
            default:   msg = "unknown error (\(handle))"
            }
            throw AccessError.activationFailed(msg)
        }

        return PosixFileHandle()
    }
}
