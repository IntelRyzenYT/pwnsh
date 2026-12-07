import Foundation

enum AccessError: LocalizedError {
    case notImplemented(String)
    case unsupportedVersion(IOSVersion)
    case activationFailed(String)
    case permissionDenied(String)
    case notFound(String)
    case notADirectory(String)
    case isADirectory(String)
    case ioError(String)
    case invalidArgument(String)

    var errorDescription: String? {
        switch self {
        case .notImplemented(let m):   return m
        case .unsupportedVersion(let v): return "no access method supports iOS \(v)"
        case .activationFailed(let m): return "activation failed: \(m)"
        case .permissionDenied(let p): return "\(p): Operation not permitted"
        case .notFound(let p):         return "\(p): No such file or directory"
        case .notADirectory(let p):    return "\(p): Not a directory"
        case .isADirectory(let p):     return "\(p): Is a directory"
        case .ioError(let m):          return m
        case .invalidArgument(let m):  return m
        }
    }
}
