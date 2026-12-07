import Foundation

struct SSHRequest {
    let host: String
    let port: Int
    let username: String
    let password: String
    let command: String
}

protocol ShellHost: AnyObject {
    var cwd: String { get set }
    var lastExitCode: Int32 { get set }
    var environment: ShellEnvironment { get }
    var handle: FileHandle { get }
    var engine: ShellEngine { get }

    var deviceModel: String { get }
    var methodName: String { get }
    var methodCredit: String { get }
    var accessLevel: AccessLevel { get }
    var iosVersion: IOSVersion { get }

    func resolve(_ path: String) -> String

    var hasInteractiveSSH: Bool { get }
    @discardableResult
    func runSSH(_ request: SSHRequest) -> Bool
    func sendToInteractiveSSH(_ line: String)
    func endInteractiveSSH()
}

extension ShellHost {
    var hasInteractiveSSH: Bool { false }
    @discardableResult
    func runSSH(_ request: SSHRequest) -> Bool { false }
    func sendToInteractiveSSH(_ line: String) {}
    func endInteractiveSSH() {}
}
