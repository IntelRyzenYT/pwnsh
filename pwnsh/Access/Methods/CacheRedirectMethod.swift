import Foundation

struct CacheRedirectMethod: AccessMethod {
    let id = "cache_redirect"
    let name = "cache_redirect"
    let credit = "pwnsh research"
    let sourceURL = ""

    let supportedVersions: [ClosedRange<IOSVersion>] = []
    let requiredEntitlements: [String] = []
    let accessLevel: AccessLevel = .appContainers

    // coming soon - still in research phase
    let mechanism =
        "Research direction: containermanagerd path-handling in " +
        "BackgroundAssets / ExtensionKit / FileProvider / DeviceActivity / " +
        "AppIntents write paths / Shortcuts"

    func activate() throws -> FileHandle {
        throw AccessError.notImplemented("cache_redirect is in research phase")
    }
}
