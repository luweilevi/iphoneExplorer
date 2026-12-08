import Foundation
import CLibIMobileDevice

/// Wraps one AFC (Apple File Conduit) connection: either the phone's media area
/// or a single app's Documents folder. NOT thread-safe; use it from one queue only
/// (DeviceSession takes care of that).
final class AFCClient {
    private var afc: afc_client_t?
    private var house: house_arrest_client_t?

    init(afc: afc_client_t, house: house_arrest_client_t? = nil) {
        self.afc = afc
        self.house = house
    }

    deinit {
        if let afc { afc_client_free(afc) }
        if let house { house_arrest_client_free(house) }
    }

    // MARK: Browsing

    func list(_ path: String) throws -> [RemoteItem] {
        var raw: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
        let err = afc_read_directory(afc, path, &raw)
        guard err == AFC_E_SUCCESS, let entries = raw else {
            throw DeviceError("Could not read “\(path)” (AFC error \(err.rawValue)).")
        }
        defer { afc_dictionary_free(entries) }

        var names: [String] = []
        var i = 0
        while let p = entries[i] {
            let name = String(cString: p)
            if name != "." && name != ".." { names.append(name) }
            i += 1
        }

        return names.map { name in
            let full = Self.join(path, name)
            let info = stat(full)
            return RemoteItem(name: name,
                              path: full,
                              isDirectory: info?.isDirectory ?? false,
                              size: info?.size ?? 0,
                              modified: info?.modified)
        }
    }

    func stat(_ path: String) -> (isDirectory: Bool, size: UInt64, modified: Date?)? {
        var raw: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
        guard afc_get_file_info(afc, path, &raw) == AFC_E_SUCCESS, let info = raw else { return nil }
        defer { afc_dictionary_free(info) }

        var dict: [String: String] = [:]
        var i = 0
        while let k = info[i], let v = info[i + 1] {
            dict[String(cString: k)] = String(cString: v)
            i += 2
        }
        let size = UInt64(dict["st_size"] ?? "") ?? 0
        // st_mtime is nanoseconds since the Unix epoch.
        let modified = Double(dict["st_mtime"] ?? "").map { Date(timeIntervalSince1970: $0 / 1_000_000_000) }
        return (dict["st_ifmt"] == "S_IFDIR", size, modified)
    }

    // MARK: Phone -> Mac

    func download(_ item: RemoteItem, into directory: URL,
                  progress: (String, Double?) -> Void) throws {
        let destination = Self.uniqueURL(directory.appendingPathComponent(item.name))
        if item.isDirectory {
            try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
            for child in try list(item.path) {
                try download(child, into: destination, progress: progress)
            }
        } else {
            progress(item.name, 0)
            try downloadFile(item.path, to: destination, total: item.size) { progress(item.name, $0) }
        }
    }

    private func downloadFile(_ remote: String, to local: URL, total: UInt64,
                              progress: (Double) -> Void) throws {
        var handle: UInt64 = 0
        var err = afc_file_open(afc, remote, AFC_FOPEN_RDONLY, &handle)
        guard err == AFC_E_SUCCESS else {
            throw DeviceError("Could not open “\(remote)” (AFC error \(err.rawValue)).")
        }
        defer { afc_file_close(afc, handle) }

        FileManager.default.createFile(atPath: local.path, contents: nil)
        let out = try FileHandle(forWritingTo: local)
        defer { try? out.close() }

        let chunk = 1 << 20
        let buffer = UnsafeMutablePointer<CChar>.allocate(capacity: chunk)
        defer { buffer.deallocate() }

        var done: UInt64 = 0
        while true {
            var read: UInt32 = 0
            err = afc_file_read(afc, handle, buffer, UInt32(chunk), &read)
            guard err == AFC_E_SUCCESS else {
                throw DeviceError("Read failed on “\(remote)” (AFC error \(err.rawValue)).")
            }
            if read == 0 { break }
            out.write(Data(bytes: buffer, count: Int(read)))
            done += UInt64(read)
            if total > 0 { progress(min(1, Double(done) / Double(total))) }
        }
    }

    // MARK: Mac -> Phone

    func upload(_ local: URL, intoDirectory remoteDir: String,
                progress: (String, Double?) -> Void) throws {
        let remote = Self.join(remoteDir, local.lastPathComponent)
        var isDir: ObjCBool = false
        FileManager.default.fileExists(atPath: local.path, isDirectory: &isDir)

        if isDir.boolValue {
            if stat(remote) == nil {
                let err = afc_make_directory(afc, remote)
                guard err == AFC_E_SUCCESS else {
                    throw DeviceError("Could not create folder “\(remote)” (AFC error \(err.rawValue)).")
                }
            }
            let children = try FileManager.default.contentsOfDirectory(
                at: local, includingPropertiesForKeys: nil)
            for child in children {
                try upload(child, intoDirectory: remote, progress: progress)
            }
        } else {
            progress(local.lastPathComponent, 0)
            try uploadFile(local, to: remote) { progress(local.lastPathComponent, $0) }
        }
    }

    private func uploadFile(_ local: URL, to remote: String, progress: (Double) -> Void) throws {
        var handle: UInt64 = 0
        let openErr = afc_file_open(afc, remote, AFC_FOPEN_WRONLY, &handle)
        guard openErr == AFC_E_SUCCESS else {
            throw DeviceError("Could not create “\(remote)” on the iPhone (AFC error \(openErr.rawValue)). "
                              + "Some folders, such as the photo library, are read-only.")
        }
        defer { afc_file_close(afc, handle) }

        let attrs = try FileManager.default.attributesOfItem(atPath: local.path)
        let total = (attrs[.size] as? NSNumber)?.uint64Value ?? 0
        let input = try FileHandle(forReadingFrom: local)
        defer { try? input.close() }

        var sent: UInt64 = 0
        while let data = try input.read(upToCount: 1 << 20), !data.isEmpty {
            var offset = 0
            while offset < data.count {
                var written: UInt32 = 0
                let err = data.withUnsafeBytes { raw -> afc_error_t in
                    let base = raw.baseAddress!.advanced(by: offset).assumingMemoryBound(to: CChar.self)
                    return afc_file_write(afc, handle, base, UInt32(data.count - offset), &written)
                }
                guard err == AFC_E_SUCCESS, written > 0 else {
                    throw DeviceError("Write failed on “\(remote)” (AFC error \(err.rawValue)).")
                }
                offset += Int(written)
            }
            sent += UInt64(data.count)
            if total > 0 { progress(min(1, Double(sent) / Double(total))) }
        }
    }

    // MARK: Organising

    func makeDirectory(_ path: String) throws {
        if stat(path) != nil {
            throw DeviceError("“\((path as NSString).lastPathComponent)” already exists here.")
        }
        let err = afc_make_directory(afc, path)
        guard err == AFC_E_SUCCESS else { throw failure("create a folder at", path, err) }
    }

    func rename(_ item: RemoteItem, to newName: String) throws {
        let parent = (item.path as NSString).deletingLastPathComponent
        let target = Self.join(parent.isEmpty ? "/" : parent, newName)
        if stat(target) != nil {
            throw DeviceError("“\(newName)” already exists here.")
        }
        let err = afc_rename_path(afc, item.path, target)
        guard err == AFC_E_SUCCESS else { throw failure("rename", item.path, err) }
    }

    /// Deletes a file, or a folder and everything in it. Symlinks are removed, never followed.
    func delete(_ item: RemoteItem, progress: (String, Double?) -> Void) throws {
        progress(item.name, nil)
        if item.isDirectory {
            for child in try list(item.path) {
                try delete(child, progress: progress)
            }
        }
        let err = afc_remove_path(afc, item.path)
        guard err == AFC_E_SUCCESS else { throw failure("delete", item.path, err) }
    }

    private func failure(_ action: String, _ path: String, _ err: afc_error_t) -> DeviceError {
        if err == AFC_E_PERM_DENIED {
            return DeviceError("iOS doesn’t allow this change here (“\(path)”). "
                               + "The photo library and system folders are read-only; app folders are not.")
        }
        return DeviceError("Could not \(action) “\(path)” (AFC error \(err.rawValue)).")
    }

    // MARK: Helpers

    static func join(_ dir: String, _ name: String) -> String {
        dir == "/" ? "/\(name)" : "\(dir)/\(name)"
    }

    /// "photo.jpg" -> "photo 2.jpg" if it already exists, so a download never overwrites.
    static func uniqueURL(_ url: URL) -> URL {
        var candidate = url
        var n = 2
        let ext = url.pathExtension
        let base = url.deletingPathExtension().lastPathComponent
        while FileManager.default.fileExists(atPath: candidate.path) {
            let name = ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)"
            candidate = url.deletingLastPathComponent().appendingPathComponent(name)
            n += 1
        }
        return candidate
    }
}
