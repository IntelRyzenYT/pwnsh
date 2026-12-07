import Foundation

struct WorseQueryMethod: AccessMethod {
    let id = "worse_query"
    let name = "worse_query"
    let credit = "forcequitOS + 0xjohnny"
    let sourceURL = "https://github.com/forcequitOS/worse_query"

    let supportedVersions: [ClosedRange<IOSVersion>] = [
        IOSVersion(26, 0, 0)...IOSVersion(26, 7, 2),
        IOSVersion(27, 0, 0)...IOSVersion(27, 2, 0)
    ]

    let requiredEntitlements = ["com.apple.security.application-groups"]

    let mechanism =
        "App Group symlink redirection → containermanagerd issues a " +
        "read-write sandbox extension for the target path, consumed via " +
        "sandbox_extension_consume()."

    var accessLevel: AccessLevel {
        IOSVersion.current().major >= 27 ? .varMobile : .appContainers
    }

    func activate() throws -> FileHandle {
        let version = IOSVersion.current()
        guard supports(version) else {
            throw AccessError.unsupportedVersion(version)
        }

        guard let group = SigningIdentity.resolveAppGroup() else {
            throw AccessError.activationFailed("no app group found in provisioning profile")
        }
        let altFlags = version.major == 26

        let handle = worse_query("/var/mobile", group, altFlags, false)
        guard handle >= 0 else {
            let msg: String
            switch handle {
            case -1:   msg = "app group unavailable"
            case -2:   msg = "failed to resolve containermanager functions"
            case -3:   msg = "failed to create query"
            case -4:   msg = "failed to create symlink"
            case -5:   msg = "query rejected by containermanagerd"
            case -6:   msg = "kernel refused sandbox extension"
            case -255: msg = "target path doesn't exist"
            default:   msg = "unknown error (\(handle))"
            }
            throw AccessError.activationFailed(msg)
        }

        return PosixFileHandle()
    }
}
