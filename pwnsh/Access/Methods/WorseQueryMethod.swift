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
            throw AccessError.activationFailed("no app group in profile")
        }

        let attempts: [(Bool, Bool)] = [
            (version.major == 26, false),
            (version.major != 26, false),
            (version.major == 26, true),
            (version.major != 26, true),
        ]

        var lastError: Int64 = 0
        for (altFlags, createDir) in attempts {
            let handle = worse_query("/var/mobile", group, altFlags, createDir)
            if handle >= 0 { return PosixFileHandle() }
            lastError = handle
            if handle == -1 || handle == -2 { break }
        }

        let detail: String
        switch lastError {
        case -1:   detail = "app group unavailable"
        case -2:   detail = "failed to resolve containermanager functions"
        case -3:   detail = "failed to create query"
        case -4:   detail = "failed to create symlink"
        case -5:   detail = "query rejected by containermanagerd"
        case -6:   detail = "no sandbox token (iOS \(version), group: \(group))"
        case -255: detail = "target path doesn't exist"
        default:   detail = "error \(lastError)"
        }
        throw AccessError.activationFailed(detail)
    }
}
