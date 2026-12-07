import SwiftUI

@main
struct PwnshApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
                .preferredColorScheme(.dark)
                .persistentSystemOverlays(.hidden)
        }
    }
}

enum LaunchState {
    case terminal(TerminalWorkspace)
    case unsupported(IOSVersion)
}

enum AccessResolver {

    static func resolve() -> LaunchState {
        let version = IOSVersion.current()
        let model = deviceModel()

        let resolved: ResolvedAccess
        let home: String

        if AppSettings.shared.terminalMode == .normal {
            resolved = ResolvedAccess(primary: JailedMethod(), fallback: nil,
                                      effectiveLevel: .sandboxed, mhaActive: false)
            home = NSHomeDirectory()
        } else if let overrideID = AppSettings.shared.accessOverrideID,
           let forced = MethodRegistry.shared.method(id: overrideID) {
            let mha = MHAMethod.isActive
            let level = mha ? max(forced.accessLevel, .allContainers) : forced.accessLevel
            resolved = ResolvedAccess(primary: forced, fallback: nil,
                                      effectiveLevel: level, mhaActive: mha)
            home = "/var/mobile"
        } else if let auto = MethodRegistry.shared.resolve(for: version) {
            resolved = auto
            home = "/var/mobile"
        } else {
            return .unsupported(version)
        }

        var handle: FileHandle = PosixFileHandle()
        var note: String? = AppSettings.shared.terminalMode == .normal ? nil :
            "method core not bridged in - reach limited to " +
            "readable paths until the open-source exploit is integrated"

        if let activated = try? resolved.primary.activate() {
            handle = activated
            note = nil
        } else if let fb = resolved.fallback, let activated = try? fb.activate() {
            handle = activated
            note = "primary method inactive - running on fallback \(fb.name)"
        }

        let factory = {
            TerminalSession(title: "pwnsh", resolved: resolved, handle: handle,
                            deviceModel: model, iosVersion: version,
                            homeDirectory: home, activationNote: note)
        }
        return .terminal(TerminalWorkspace(factory: factory))
    }

    static func deviceModel() -> String {
        if let product = MobileGestalt.copyAnswer("ProductType") { return product }
        var size = 0
        sysctlbyname("hw.machine", nil, &size, nil, 0)
        guard size > 0 else { return "iPhone" }
        var buffer = [CChar](repeating: 0, count: size)
        sysctlbyname("hw.machine", &buffer, &size, nil, 0)
        return String(cString: buffer)
    }
}
