import Foundation

struct JailbreakMethod: AccessMethod {
    let id = "jailbreak"
    let name = "jailbreak"
    let credit = "public jailbreak (bridged per build)"
    let sourceURL = ""

    let supportedVersions: [ClosedRange<IOSVersion>] = [
        IOSVersion(1, 0, 0)...IOSVersion(18, 99, 99),
        IOSVersion(26, 0, 0)...IOSVersion(26, 0, 1)
    ]

    let requiredEntitlements: [String] = []
    let accessLevel: AccessLevel = .rootFilesystem

    let mechanism =
        "Runs on top of an existing published jailbreak for the build " +
        "(iOS ≤18 or 26.0/26.0.1) to get root + whole-filesystem r/w. " +
        "The jailbreak itself is bridged in, not implemented here."

    func activate() throws -> FileHandle {
        let version = IOSVersion.current()
        guard supports(version) else {
            throw AccessError.unsupportedVersion(version)
        }

        let probe = "/var/root/.pwnsh_probe"
        let fd = open(probe, O_WRONLY | O_CREAT, 0o644)
        guard fd >= 0 else {
            throw AccessError.activationFailed("jailbreak not active — no root access")
        }
        close(fd)
        unlink(probe)

        return PosixFileHandle()
    }
}
