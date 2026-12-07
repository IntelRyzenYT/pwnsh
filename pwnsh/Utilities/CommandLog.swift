import Foundation

struct CommandLogEntry {
    let date: Date
    let line: String
    let exitCode: Int32
    let outputLines: Int
}

final class CommandLog {
    static let shared = CommandLog()

    private let lock = NSLock()
    private var entries: [CommandLogEntry] = []

    func record(line: String, exitCode: Int32, outputLines: Int) {
        let entry = CommandLogEntry(date: Date(), line: line,
                                    exitCode: exitCode, outputLines: outputLines)
        lock.lock()
        entries.append(entry)
        if entries.count > 500 { entries.removeFirst(entries.count - 500) }
        lock.unlock()
    }

    func snapshot() -> [CommandLogEntry] {
        lock.lock()
        defer { lock.unlock() }
        return entries
    }

    func clear() {
        lock.lock()
        entries.removeAll()
        lock.unlock()
    }
}
