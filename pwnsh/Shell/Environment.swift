import Foundation

final class ShellEnvironment {

    private(set) var vars: [String: String] = [:]
    private(set) var aliases: [String: String] = [:]
    private(set) var history: [String] = []

    private let maxHistory = 1000

    private let historyURL: URL
    private let aliasURL: URL

    init() {
        let docs = FileManager.default.urls(for: .documentDirectory,
                                            in: .userDomainMask).first!
        historyURL = docs.appendingPathComponent("pwnsh_history")
        aliasURL = docs.appendingPathComponent("pwnsh_aliases.plist")
        loadHistory()
        loadAliases()
    }

    func set(_ key: String, _ value: String) { vars[key] = value }
    func get(_ key: String) -> String? { vars[key] }
    func unset(_ key: String) { vars.removeValue(forKey: key) }

    func seed(home: String, device: String, iosVersion: String,
              method: String, level: String) {
        vars["HOME"] = home
        vars["PWD"] = home
        vars["DEVICE"] = device
        vars["IOS_VERSION"] = iosVersion
        vars["ACCESS_METHOD"] = method
        vars["ACCESS_LEVEL"] = level
        vars["SHELL"] = "pwnsh"
        vars["TERM"] = "pwnsh-256color"
        vars["USER"] = "mobile"
    }

    func setAlias(_ name: String, _ expansion: String) {
        aliases[name] = expansion
        saveAliases()
    }

    func removeAlias(_ name: String) {
        aliases.removeValue(forKey: name)
        saveAliases()
    }

    func appendHistory(_ line: String) {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        if history.last == trimmed { return }
        history.append(trimmed)
        if history.count > maxHistory {
            history.removeFirst(history.count - maxHistory)
        }
        saveHistory()
    }

    func clearHistory() {
        history.removeAll()
        saveHistory()
    }

    private func loadHistory() {
        guard let text = try? String(contentsOf: historyURL, encoding: .utf8) else { return }
        history = text.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
    }

    private func saveHistory() {
        try? history.joined(separator: "\n").write(to: historyURL, atomically: true, encoding: .utf8)
    }

    private func loadAliases() {
        guard let data = try? Data(contentsOf: aliasURL),
              let dict = try? PropertyListSerialization.propertyList(
                from: data, options: [], format: nil) as? [String: String] else { return }
        aliases = dict
    }

    private func saveAliases() {
        guard let data = try? PropertyListSerialization.data(
            fromPropertyList: aliases, format: .binary, options: 0) else { return }
        try? data.write(to: aliasURL)
    }
}
