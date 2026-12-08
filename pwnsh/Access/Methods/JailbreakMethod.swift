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

    private static let jailbreakIndicators: [String] = [
        "/var/jb",
        "/var/LIB",
        "/var/binpack",
        "/Applications/Cydia.app",
        "/Applications/Sileo.app",
        "/Applications/Zebra.app",
        "/usr/bin/ssh",
        "/usr/sbin/sshd",
        "/usr/libexec/cydia",
        "/private/var/mobile/Library/Cydia",
        "/etc/apt/sources.list.d",
        "/var/mobile/Library/Preferences/com.saurik.Cydia.plist"
    ]

    func activate() throws -> FileHandle {
        let version = IOSVersion.current()
        guard supports(version) else {
            throw AccessError.unsupportedVersion(version)
        }

        for path in Self.jailbreakIndicators {
            if access(path, F_OK) == 0 {
                return PosixFileHandle()
            }
        }

        let probe = "/var/mobile/.pwnsh_probe_\(ProcessInfo.processInfo.processIdentifier)"
        let fd = open(probe, O_WRONLY | O_CREAT, 0o644)
        if fd >= 0 {
            close(fd)
            unlink(probe)
            return PosixFileHandle()
        }

        throw AccessError.activationFailed("jailbreak not active — no root access")
    }
}
