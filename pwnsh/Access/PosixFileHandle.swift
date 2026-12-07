import Foundation

final class PosixFileHandle: FileHandle {

    private let fm = FileManager.default

    func contentsOfDirectory(at path: String) throws -> [FileItem] {
        guard fileExists(at: path) else { throw AccessError.notFound(path) }
        guard isDirectory(at: path) else { throw AccessError.notADirectory(path) }

        let names: [String]
        do {
            names = try fm.contentsOfDirectory(atPath: path)
        } catch {
            throw mapError(error, path: path)
        }

        return names.compactMap { name in
            let full = (path as NSString).appendingPathComponent(name)
            return makeItem(name: name, path: full)
        }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    func readFile(at path: String) throws -> Data {
        guard fileExists(at: path) else { throw AccessError.notFound(path) }
        if isDirectory(at: path) { throw AccessError.isADirectory(path) }
        do {
            return try Data(contentsOf: URL(fileURLWithPath: path))
        } catch {
            throw mapError(error, path: path)
        }
    }

    func writeFile(at path: String, data: Data) throws {
        do {
            try data.write(to: URL(fileURLWithPath: path))
        } catch {
            throw mapError(error, path: path)
        }
    }

    func createDirectory(at path: String) throws {
        do {
            try fm.createDirectory(atPath: path,
                                   withIntermediateDirectories: false)
        } catch {
            throw mapError(error, path: path)
        }
    }

    func removeItem(at path: String) throws {
        guard fileExists(at: path) else { throw AccessError.notFound(path) }
        do {
            try fm.removeItem(atPath: path)
        } catch {
            throw mapError(error, path: path)
        }
    }

    func moveItem(from: String, to: String) throws {
        guard fileExists(at: from) else { throw AccessError.notFound(from) }
        do {
            if fileExists(at: to), !isDirectory(at: to) {
                try? fm.removeItem(atPath: to)
            }
            try fm.moveItem(atPath: from, toPath: to)
        } catch {
            throw mapError(error, path: to)
        }
    }

    func copyItem(from: String, to: String) throws {
        guard fileExists(at: from) else { throw AccessError.notFound(from) }
        do {
            if fileExists(at: to), !isDirectory(at: to) {
                try? fm.removeItem(atPath: to)
            }
            try fm.copyItem(atPath: from, toPath: to)
        } catch {
            throw mapError(error, path: to)
        }
    }

    func createSymlink(at path: String, pointingTo target: String) throws {
        do {
            try fm.createSymbolicLink(atPath: path, withDestinationPath: target)
        } catch {
            throw mapError(error, path: path)
        }
    }

    func fileAttributes(at path: String) throws -> FileAttributes {
        var st = stat()
        guard lstat(path, &st) == 0 else {
            throw mapErrno(errno, path: path)
        }

        let type = fileType(mode: st.st_mode, isExecutable: (st.st_mode & S_IXUSR) != 0)
        var linkDest: String?
        if (st.st_mode & S_IFMT) == S_IFLNK {
            linkDest = try? fm.destinationOfSymbolicLink(atPath: path)
        }

        return FileAttributes(
            path: path,
            type: type,
            size: Int64(st.st_size),
            blocks: Int64(st.st_blocks),
            posixPermissions: Int16(st.st_mode & 0o7777),
            ownerID: Int(st.st_uid),
            groupID: Int(st.st_gid),
            ownerName: userName(uid: st.st_uid),
            groupName: groupName(gid: st.st_gid),
            linkCount: Int(st.st_nlink),
            inode: UInt64(st.st_ino),
            deviceID: Int(st.st_dev),
            modificationDate: date(st.st_mtimespec),
            accessDate: date(st.st_atimespec),
            creationDate: date(st.st_birthtimespec),
            symlinkDestination: linkDest)
    }

    func fileExists(at path: String) -> Bool {
        var st = stat()
        return lstat(path, &st) == 0
    }

    func isDirectory(at path: String) -> Bool {
        var st = stat()
        guard stat(path, &st) == 0 else { return false }
        return (st.st_mode & S_IFMT) == S_IFDIR
    }

    func isReadable(path: String) -> Bool { access(path, R_OK) == 0 }
    func isWritable(path: String) -> Bool { access(path, W_OK) == 0 }

    private func makeItem(name: String, path: String) -> FileItem? {
        var st = stat()
        guard lstat(path, &st) == 0 else {
            return FileItem(name: name, path: path, type: .unknown, size: 0,
                            modificationDate: nil, posixPermissions: 0,
                            symlinkDestination: nil)
        }
        let isExec = (st.st_mode & S_IXUSR) != 0
        let type = fileType(mode: st.st_mode, isExecutable: isExec)
        var linkDest: String?
        if (st.st_mode & S_IFMT) == S_IFLNK {
            linkDest = try? fm.destinationOfSymbolicLink(atPath: path)
        }
        return FileItem(name: name, path: path, type: type,
                        size: Int64(st.st_size),
                        modificationDate: date(st.st_mtimespec),
                        posixPermissions: Int16(st.st_mode & 0o7777),
                        symlinkDestination: linkDest)
    }

    private func fileType(mode: mode_t, isExecutable: Bool) -> FileItemType {
        switch mode & S_IFMT {
        case S_IFDIR:  return .directory
        case S_IFLNK:  return .symlink
        case S_IFSOCK: return .socket
        case S_IFIFO:  return .fifo
        case S_IFBLK:  return .blockDevice
        case S_IFCHR:  return .characterDevice
        case S_IFREG:  return isExecutable ? .executable : .regular
        default:       return .unknown
        }
    }

    private func date(_ ts: timespec) -> Date? {
        guard ts.tv_sec != 0 else { return nil }
        return Date(timeIntervalSince1970:
                        TimeInterval(ts.tv_sec) + TimeInterval(ts.tv_nsec) / 1e9)
    }

    private func userName(uid: uid_t) -> String? {
        guard let pw = getpwuid(uid) else { return nil }
        return String(cString: pw.pointee.pw_name)
    }

    private func groupName(gid: gid_t) -> String? {
        guard let gr = getgrgid(gid) else { return nil }
        return String(cString: gr.pointee.gr_name)
    }

    private func mapError(_ error: Error, path: String) -> AccessError {
        let ns = error as NSError
        if ns.domain == NSCocoaErrorDomain {
            switch ns.code {
            case NSFileNoSuchFileError, NSFileReadNoSuchFileError:
                return .notFound(path)
            case NSFileWriteNoPermissionError, NSFileReadNoPermissionError:
                return .permissionDenied(path)
            default:
                break
            }
        }
        return .ioError("\(path): \(ns.localizedDescription)")
    }

    private func mapErrno(_ err: Int32, path: String) -> AccessError {
        switch err {
        case ENOENT: return .notFound(path)
        case EACCES, EPERM: return .permissionDenied(path)
        case ENOTDIR: return .notADirectory(path)
        case EISDIR: return .isADirectory(path)
        default: return .ioError("\(path): \(String(cString: strerror(err)))")
        }
    }
}
