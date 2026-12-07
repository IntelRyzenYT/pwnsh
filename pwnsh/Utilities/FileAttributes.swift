import Foundation

struct FileAttributes {
    let path: String
    let type: FileItemType
    let size: Int64
    let blocks: Int64
    let posixPermissions: Int16
    let ownerID: Int
    let groupID: Int
    let ownerName: String?
    let groupName: String?
    let linkCount: Int
    let inode: UInt64
    let deviceID: Int
    let modificationDate: Date?
    let accessDate: Date?
    let creationDate: Date?
    let symlinkDestination: String?

    var octalPermissions: String {
        String(format: "%04o", posixPermissions)
    }

    var symbolicPermissions: String {
        Formatters.permissionString(type: type, mode: posixPermissions)
    }
}
