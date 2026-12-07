import Foundation
import Citadel
import NIOCore
import Darwin

private final class UnfairLock: @unchecked Sendable {
    private var lock = os_unfair_lock()

    func withLock<T>(_ body: () -> T) -> T {
        os_unfair_lock_lock(&lock)
        defer { os_unfair_lock_unlock(&lock) }
        return body()
    }
}

enum InteractiveSSHError: LocalizedError {
    case endedBeforeStart

    var errorDescription: String? {
        "SSH session ended before the remote shell was ready"
    }
}

final class InteractiveSSHSession: @unchecked Sendable {

    private let outputHandler: (String) -> Void
    private let closeHandler: () -> Void

    private let stateLock = UnfairLock()
    private var client: SSHClient?
    private var writer: TTYStdinWriter?
    private var readerTask: Task<Void, Never>?

    private let readinessLock = UnfairLock()
    private var didResume = false

    init(outputHandler: @escaping (String) -> Void,
         closeHandler: @escaping () -> Void) {
        self.outputHandler = outputHandler
        self.closeHandler = closeHandler
    }

    deinit {
        let task = stateLock.withLock { readerTask }
        task?.cancel()
    }

    func start(host: String, port: Int, username: String, password: String) async throws {
        let settings = Self.settings(host: host, port: port,
                                     username: username, password: password)

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let task = Task.detached { [weak self] in
                guard let self else {
                    continuation.resume(throwing: InteractiveSSHError.endedBeforeStart)
                    return
                }

                do {
                    let client = try await SSHClient.connect(to: settings)
                    self.stateLock.withLock { self.client = client }

                    try await client.withTTY { inbound, outbound in
                        self.stateLock.withLock { self.writer = outbound }
                        self.resumeOnce(continuation, with: .success(()))

                        for try await event in inbound {
                            switch event {
                            case .stdout(let buffer), .stderr(let buffer):
                                let text = String(decoding: buffer.readableBytesView,
                                                  as: UTF8.self)
                                DispatchQueue.main.async { self.outputHandler(text) }
                            }
                        }
                    }
                } catch {
                    self.resumeOnce(continuation, with: .failure(error))
                    DispatchQueue.main.async {
                        self.outputHandler("\nssh: \(error.localizedDescription)\n")
                    }
                }

                DispatchQueue.main.async { self.closeHandler() }
            }
            self.stateLock.withLock { self.readerTask = task }
        }
    }

    func send(_ line: String) {
        let writer = stateLock.withLock { self.writer }
        guard let writer else { return }
        Task.detached {
            var buffer = ByteBufferAllocator().buffer(capacity: line.utf8.count)
            buffer.writeBytes(line.utf8)
            try? await writer.write(buffer)
        }
    }

    func close() {
        let (client, task) = stateLock.withLock { () -> (SSHClient?, Task<Void, Never>?) in
            let result = (self.client, self.readerTask)
            self.writer = nil
            self.client = nil
            self.readerTask = nil
            return result
        }

        task?.cancel()
        guard let client else { return }
        Task.detached { try? await client.close() }
    }

    static func settings(host: String, port: Int, username: String,
                         password: String) -> SSHClientSettings {
        SSHClientSettings(
            host: host,
            port: port,
            authenticationMethod: {
                .passwordBased(username: username, password: password)
            },
            hostKeyValidator: .acceptAnything()
        )
    }

    private func resumeOnce(_ continuation: CheckedContinuation<Void, Error>,
                            with result: Result<Void, Error>) {
        let first = readinessLock.withLock { () -> Bool in
            let wasFirst = !didResume
            didResume = true
            return wasFirst
        }
        if first { continuation.resume(with: result) }
    }
}

enum SSHExecRunner {
    static func run(host: String, port: Int, username: String,
                    password: String, command: String) async throws -> String {
        let settings = InteractiveSSHSession.settings(host: host, port: port,
                                                      username: username,
                                                      password: password)
        let client = try await SSHClient.connect(to: settings)
        defer { Task { try? await client.close() } }
        let buffer = try await client.executeCommand(
            command, maxResponseSize: 1 << 20, mergeStreams: true)
        return String(decoding: buffer.readableBytesView, as: UTF8.self)
    }
}
