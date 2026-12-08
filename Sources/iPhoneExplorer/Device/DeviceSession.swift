import Foundation

typealias ProgressReport = @Sendable (String, Double?) -> Void

/// All libimobiledevice calls block, and its handles are not thread-safe, so every call
/// for one phone runs on this serial queue. The public API is async so the UI never freezes.
final class DeviceSession: @unchecked Sendable {
    let udid: String
    private(set) var deviceName = "iPhone"

    private let queue: DispatchQueue
    private var connection: DeviceConnection?
    private var clients: [String: AFCClient] = [:]

    private init(udid: String) {
        self.udid = udid
        self.queue = DispatchQueue(label: "iPhoneExplorer.device.\(udid)")
    }

    static func connect(udid: String) async throws -> DeviceSession {
        let session = DeviceSession(udid: udid)
        try await session.run {
            let connection = try DeviceConnection(udid: udid)
            session.connection = connection
            session.deviceName = connection.name
        }
        return session
    }

    func roots() async throws -> [RemoteRoot] {
        try await run {
            guard let connection = self.connection else { throw DeviceError("Not connected.") }
            return try connection.roots()
        }
    }

    func list(root: RemoteRoot, path: String) async throws -> [RemoteItem] {
        try await run {
            do {
                return try self.client(for: root).list(path)
            } catch {
                self.clients[root.id] = nil   // force a fresh connection next time
                throw error
            }
        }
    }

    func download(_ items: [RemoteItem], root: RemoteRoot, to directory: URL,
                  progress: @escaping ProgressReport) async throws {
        try await run {
            let client = try self.client(for: root)
            for item in items { try client.download(item, into: directory, progress: progress) }
        }
    }

    func upload(_ urls: [URL], root: RemoteRoot, intoDirectory directory: String,
                progress: @escaping ProgressReport) async throws {
        try await run {
            let client = try self.client(for: root)
            for url in urls { try client.upload(url, intoDirectory: directory, progress: progress) }
        }
    }

    func makeDirectory(root: RemoteRoot, path: String) async throws {
        try await run { try self.client(for: root).makeDirectory(path) }
    }

    func rename(_ item: RemoteItem, to newName: String, root: RemoteRoot) async throws {
        try await run { try self.client(for: root).rename(item, to: newName) }
    }

    func delete(_ items: [RemoteItem], root: RemoteRoot,
                progress: @escaping ProgressReport) async throws {
        try await run {
            let client = try self.client(for: root)
            for item in items { try client.delete(item, progress: progress) }
        }
    }

    func close() {
        queue.async {
            self.clients.removeAll()
            self.connection = nil
        }
    }

    // MARK: Internals

    private func client(for root: RemoteRoot) throws -> AFCClient {
        if let existing = clients[root.id] { return existing }
        guard let connection else { throw DeviceError("Not connected.") }
        let client: AFCClient
        switch root.kind {
        case .media: client = try connection.openMediaClient()
        case .app(let bundleID): client = try connection.openAppClient(bundleID: bundleID)
        }
        clients[root.id] = client
        return client
    }

    private func run<T>(_ work: @escaping () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                do { continuation.resume(returning: try work()) }
                catch { continuation.resume(throwing: error) }
            }
        }
    }
}
