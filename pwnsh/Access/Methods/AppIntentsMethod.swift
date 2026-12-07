import Foundation

struct AppIntentsMethod: AccessMethod {
    let id = "appintents_traversal"
    let name = "CVE-2026-28995"
    let credit = "Tony Gorez, Vamshi Paili"
    let sourceURL = "https://nvd.nist.gov/vuln/detail/CVE-2026-28995"

    // coming soon - no public poc available yet
    let supportedVersions: [ClosedRange<IOSVersion>] = []

    let requiredEntitlements: [String] = []
    let accessLevel: AccessLevel = .appContainers

    let mechanism =
        "Path traversal via ../ in App Intents read calls. Read-only; " +
        "patched in iOS 26.5."

    func canWrite(path: String) -> Bool { false }

    func activate() throws -> FileHandle {
        throw AccessError.notImplemented("App Intents traversal is coming soon")
    }
}
