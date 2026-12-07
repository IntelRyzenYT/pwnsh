import Foundation

protocol FileHandle {
    func contentsOfDirectory(at path: String) throws -> [FileItem]
    func readFile(at path: String) throws -> Data
    func writeFile(at path: String, data: Data) throws
    func createDirectory(at path: String) throws
    func removeItem(at path: String) throws
    func moveItem(from: String, to: String) throws
    func copyItem(from: String, to: String) throws
    func createSymlink(at path: String, pointingTo target: String) throws
    func fileAttributes(at path: String) throws -> FileAttributes
    func fileExists(at path: String) -> Bool
    func isDirectory(at path: String) -> Bool
    func isReadable(path: String) -> Bool
    func isWritable(path: String) -> Bool
}
