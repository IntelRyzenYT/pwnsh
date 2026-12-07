import Foundation

enum AsyncBridge {
    static func run<T>(_ body: @escaping () async throws -> T) throws -> T {
        let semaphore = DispatchSemaphore(value: 0)
        var box: Result<T, Error>?
        Task.detached {
            do { box = .success(try await body()) }
            catch { box = .failure(error) }
            semaphore.signal()
        }
        semaphore.wait()
        guard let box else {
            throw NSError(domain: "pwnsh.async", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "async task returned no result"])
        }
        return try box.get()
    }
}
