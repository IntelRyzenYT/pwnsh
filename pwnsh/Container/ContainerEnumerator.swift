import Foundation

final class ContainerEnumerator {

    private let handle: FileHandle
    init(handle: FileHandle) {
        self.handle = handle
    }

    private static let classRoots: [(ContainerClass, String)] = [
        (.appData,        "/var/mobile/Containers/Data/Application"),
        (.appGroup,       "/var/mobile/Containers/Shared/AppGroup"),
        (.pluginKit,      "/var/mobile/Containers/Data/PluginKitPlugin"),
        (.internalDaemon, "/var/mobile/Containers/Data/InternalDaemon"),
        (.systemData,     "/var/containers/Data/System"),
        (.systemGroup,    "/var/containers/Shared/SystemGroup")
    ]

    private static let metadataName =
        ".com.apple.mobile_container_manager.metadata.plist"

    func enumerateAll() -> [ContainerInfo] {
        var results: [ContainerInfo] = []
        for (klass, root) in Self.classRoots {
            guard handle.isDirectory(at: root) else { continue }
            guard let entries = try? handle.contentsOfDirectory(at: root) else { continue }
            for entry in entries where entry.isDirectory {
                if let info = describe(uuid: entry.name, path: entry.path, class: klass) {
                    results.append(info)
                } else {
                    results.append(ContainerInfo(
                        bundleID: "<unknown>",
                        containerUUID: entry.name,
                        path: entry.path,
                        containerClass: klass,
                        displayName: nil))
                }
            }
        }
        return results.sorted {
            $0.bundleID.localizedCaseInsensitiveCompare($1.bundleID) == .orderedAscending
        }
    }

    func enumerate(class klass: ContainerClass) -> [ContainerInfo] {
        enumerateAll().filter { $0.containerClass == klass }
    }

    private func describe(uuid: String, path: String, class klass: ContainerClass) -> ContainerInfo? {
        let metaPath = (path as NSString).appendingPathComponent(Self.metadataName)
        guard handle.fileExists(at: metaPath),
              let data = try? handle.readFile(at: metaPath),
              let parsed = try? PlistHelper.parse(data),
              let plist = parsed as? [String: Any] else {
            return nil
        }

        let bundleID =
            (plist["MCMMetadataIdentifier"] as? String) ??
            (plist["identifier"] as? String) ??
            (plist["MCMMetadataUUID"] as? String) ??
            "<unknown>"

        let displayName =
            (plist["MCMMetadataDisplayName"] as? String) ??
            (plist["displayName"] as? String)

        return ContainerInfo(
            bundleID: bundleID,
            containerUUID: uuid,
            path: path,
            containerClass: klass,
            displayName: displayName)
    }
}
