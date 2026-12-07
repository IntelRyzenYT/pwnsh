import Foundation

struct JailedMethod: AccessMethod {
    let id = "jailed"
    let name = "normal"
    let credit = "iOS sandbox"
    let sourceURL = ""

    let supportedVersions: [ClosedRange<IOSVersion>] = []
    let requiredEntitlements: [String] = []
    let accessLevel: AccessLevel = .sandboxed

    let mechanism =
        "Normal terminal mode - no escape. Reads and writes only the app's " +
        "own container plus world-readable system paths."

    func activate() throws -> FileHandle { PosixFileHandle() }
}
