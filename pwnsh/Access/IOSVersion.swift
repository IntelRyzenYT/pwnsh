import Foundation
#if canImport(UIKit)
import UIKit
#endif

struct IOSVersion: Comparable, CustomStringConvertible, Equatable {
    let major: Int
    let minor: Int
    let patch: Int
    let buildID: String?

    init(_ major: Int, _ minor: Int, _ patch: Int = 0, build buildID: String? = nil) {
        self.major = major
        self.minor = minor
        self.patch = patch
        self.buildID = buildID
    }

    init?(string: String, build buildID: String? = nil) {
        let parts = string.split(separator: ".").map { Int($0) }
        guard let first = parts.first, let major = first else { return nil }
        self.major = major
        self.minor = parts.count > 1 ? (parts[1] ?? 0) : 0
        self.patch = parts.count > 2 ? (parts[2] ?? 0) : 0
        self.buildID = buildID
    }

    var description: String {
        patch == 0 ? "\(major).\(minor)" : "\(major).\(minor).\(patch)"
    }

    var detailedDescription: String {
        if let buildID {
            return "\(description) (\(buildID))"
        }
        return description
    }

    static func < (lhs: IOSVersion, rhs: IOSVersion) -> Bool {
        if lhs.major != rhs.major { return lhs.major < rhs.major }
        if lhs.minor != rhs.minor { return lhs.minor < rhs.minor }
        return lhs.patch < rhs.patch
    }

    static func == (lhs: IOSVersion, rhs: IOSVersion) -> Bool {
        lhs.major == rhs.major && lhs.minor == rhs.minor && lhs.patch == rhs.patch
    }

    static func current() -> IOSVersion {
        let pinfo = ProcessInfo.processInfo.operatingSystemVersion
        let build = systemBuildIdentifier()

        #if canImport(UIKit)
        if let parsed = IOSVersion(string: UIDevice.current.systemVersion, build: build) {
            return parsed
        }
        #endif

        return IOSVersion(pinfo.majorVersion, pinfo.minorVersion,
                          pinfo.patchVersion, build: build)
    }

    static func systemBuildIdentifier() -> String? {
        var size = 0
        guard sysctlbyname("kern.osversion", nil, &size, nil, 0) == 0, size > 0 else {
            return nil
        }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname("kern.osversion", &buffer, &size, nil, 0) == 0 else {
            return nil
        }
        return String(cString: buffer)
    }
}
