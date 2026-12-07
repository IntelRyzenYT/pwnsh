import Foundation

struct MHAMethod: AccessMethod {
    let id = "mha"
    let name = "MobileHouseArrest"
    let credit = "0xjohnny"
    let sourceURL = ""

    // coming soon - needs trollstore or paid cert to sign as MHA
    let supportedVersions: [ClosedRange<IOSVersion>] = []

    let requiredEntitlements: [String] = []
    let accessLevel: AccessLevel = .allContainers

    let mechanism =
        "Signing identity com.apple.mobile.MobileHouseArrest makes " +
        "containermanagerd grant all container classes. Requires " +
        "TrollStore or a paid cert - not free sideloading."

    static let signingIdentifier = "com.apple.mobile.MobileHouseArrest"

    static var isActive: Bool {
        SigningIdentity.codeSigningIdentifier() == signingIdentifier
    }

    func activate() throws -> FileHandle {
        throw AccessError.notImplemented("MHA is coming soon")
    }
}
