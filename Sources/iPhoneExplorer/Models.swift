import Foundation

/// A top-level location on the phone that you can browse (like a drive in Windows Explorer).
struct RemoteRoot: Identifiable, Hashable {
    enum Kind: Hashable {
        case media                    // /DCIM and friends, via com.apple.afc
        case app(bundleID: String)    // an app's Documents folder, via house_arrest
    }

    let id: String
    let title: String
    let kind: Kind

    var systemImage: String {
        switch kind {
        case .media: return "photo.on.rectangle.angled"
        case .app: return "app.fill"
        }
    }
}

/// One file or folder on the phone.
struct RemoteItem: Identifiable, Hashable {
    let name: String
    let path: String
    let isDirectory: Bool
    let size: UInt64
    let modified: Date?

    var id: String { path }

    var sizeText: String {
        isDirectory ? "—" : ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)
    }

    var modifiedText: String {
        modified?.formatted(date: .abbreviated, time: .shortened) ?? "—"
    }
}

struct DeviceError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

/// A pending “type a name” dialog (rename or new folder).
struct NamePrompt: Identifiable {
    enum Kind {
        case rename(RemoteItem)
        case newFolder
    }
    let id = UUID()
    let kind: Kind
    let title: String
    let initialName: String
    let actionTitle: String
}

/// Where files are staged on the Mac while they are being dragged out of the phone.
enum DragStaging {
    static let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("iPhoneExplorer-drag", isDirectory: true)

    static func clean() { try? FileManager.default.removeItem(at: root) }
}

/// Copies of phone files made so the Mac can open them with their usual app.
enum OpenStaging {
    static let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("iPhoneExplorer-open", isDirectory: true)

    static func clean() { try? FileManager.default.removeItem(at: root) }
}
