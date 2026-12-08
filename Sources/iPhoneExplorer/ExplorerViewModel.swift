import SwiftUI
import AppKit
import UniformTypeIdentifiers

@MainActor
final class ExplorerViewModel: ObservableObject {
    struct Transfer {
        var title: String
        var detail = ""
        var fraction: Double?
    }

    @Published var isConnected = false
    @Published var isLoading = false
    @Published var statusMessage = "Looking for an iPhone…"
    @Published var deviceName = "iPhone"
    @Published var roots: [RemoteRoot] = []
    @Published var selectedRootID: String?
    @Published var path = "/"
    @Published var items: [RemoteItem] = []
    @Published var selection = Set<RemoteItem.ID>()
    @Published var transfer: Transfer?
    @Published var errorMessage: String?
    @Published var pendingDelete: [RemoteItem]?
    @Published var namePrompt: NamePrompt?

    private var session: DeviceSession?
    private var pollTask: Task<Void, Never>?
    private var isConnecting = false

    var mediaRoots: [RemoteRoot] {
        roots.filter { if case .media = $0.kind { return true } else { return false } }
    }
    var appRoots: [RemoteRoot] {
        roots.filter { if case .app = $0.kind { return true } else { return false } }
    }
    var currentRoot: RemoteRoot? { roots.first { $0.id == selectedRootID } }
    var canGoUp: Bool { path != "/" }

    // MARK: Device detection

    func startMonitoring() {
        guard pollTask == nil else { return }
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.poll()
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
    }

    private func poll() async {
        let udids = await Task.detached { DeviceDiscovery.connectedUDIDs() }.value

        if let active = session?.udid, !udids.contains(active) {
            disconnect()
            statusMessage = "The iPhone was disconnected."
        }
        guard session == nil, !isConnecting else { return }
        guard let udid = udids.first else {
            if !statusMessage.hasPrefix("The iPhone was") { statusMessage = "Connect your iPhone with a USB cable." }
            return
        }
        await connect(udid)
    }

    private func connect(_ udid: String) async {
        isConnecting = true
        defer { isConnecting = false }
        do {
            let newSession = try await DeviceSession.connect(udid: udid)
            let roots = try await newSession.roots()
            session = newSession
            deviceName = newSession.deviceName
            self.roots = roots
            isConnected = true
            statusMessage = ""
            selectedRootID = roots.first?.id   // the view reacts and opens it
        } catch {
            statusMessage = error.localizedDescription   // e.g. “Tap Trust on your iPhone”
        }
    }

    private func disconnect() {
        session?.close()
        session = nil
        isConnected = false
        roots = []
        selectedRootID = nil
        items = []
        path = "/"
        selection = []
        transfer = nil
        pendingDelete = nil
        namePrompt = nil
    }

    // MARK: Navigation

    func openSelectedRoot() async {
        path = "/"
        await reload()
    }

    func reload() async {
        guard let session, let root = currentRoot else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let result = try await session.list(root: root, path: path)
            items = result.sorted {
                if $0.isDirectory != $1.isDirectory { return $0.isDirectory }
                return $0.name.localizedStandardCompare($1.name) == .orderedAscending
            }
            selection = []
        } catch {
            items = []
            errorMessage = error.localizedDescription
        }
    }

    func navigate(to newPath: String) async {
        path = newPath
        await reload()
    }

    func goUp() async {
        let parent = (path as NSString).deletingLastPathComponent
        await navigate(to: parent.isEmpty ? "/" : parent)
    }

    /// Double-click: enter a folder, or copy a file off the phone and open it on the Mac.
    func open(ids: Set<RemoteItem.ID>) async {
        guard ids.count == 1, let item = items.first(where: { ids.contains($0.id) }) else { return }
        if item.isDirectory {
            await navigate(to: item.path)
        } else {
            await openLocally(item)
        }
    }

    private func openLocally(_ item: RemoteItem) async {
        guard let session, let root = currentRoot else { return }
        let folder = OpenStaging.root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            errorMessage = error.localizedDescription
            return
        }

        await runTransfer(title: "Opening \(item.name)") { report in
            try await session.download([item], root: root, to: folder, progress: report)
        }

        let local = folder.appendingPathComponent(item.name)
        guard FileManager.default.fileExists(atPath: local.path) else { return }
        if !NSWorkspace.shared.open(local) {
            errorMessage = "No application can open “\(item.name)”."
        }
    }

    // MARK: Phone -> Mac

    func download(ids: Set<RemoteItem.ID>) async {
        guard let session, let root = currentRoot else { return }
        let chosen = items.filter { ids.contains($0.id) }
        guard !chosen.isEmpty else { return }

        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = "Download Here"
        panel.message = "Choose where to save \(chosen.count == 1 ? chosen[0].name : "\(chosen.count) items")"
        guard panel.runModal() == .OK, let folder = panel.url else { return }

        await runTransfer(title: "Downloading from \(root.title)") { report in
            try await session.download(chosen, root: root, to: folder, progress: report)
        }
    }

    /// Called when the user starts dragging a row. The file is only copied off the phone
    /// when a drop target (Finder, the Desktop, another app) actually asks for it.
    func dragProvider(for item: RemoteItem) -> NSItemProvider {
        let provider = NSItemProvider()
        provider.suggestedName = item.name
        guard let session, let root = currentRoot else { return provider }

        let type: UTType = item.isDirectory
            ? .folder
            : (UTType(filenameExtension: (item.name as NSString).pathExtension) ?? .data)
        let staging = DragStaging.root

        provider.registerFileRepresentation(forTypeIdentifier: type.identifier,
                                            fileOptions: [],
                                            visibility: .all) { completion in
            let progress = Progress(totalUnitCount: 100)
            Task.detached {
                do {
                    let folder = staging.appendingPathComponent(UUID().uuidString, isDirectory: true)
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    try await session.download([item], root: root, to: folder) { _, fraction in
                        if let fraction { progress.completedUnitCount = Int64(fraction * 100) }
                    }
                    completion(folder.appendingPathComponent(item.name), false, nil)
                } catch {
                    completion(nil, false, error)
                }
            }
            return progress
        }
        return provider
    }

    // MARK: Mac -> Phone

    func chooseFilesToUpload() async {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = "Upload"
        guard panel.runModal() == .OK else { return }
        await upload(panel.urls)
    }

    /// `destination` is a folder path on the phone; nil means the folder currently shown.
    func upload(_ urls: [URL], to destination: String? = nil) async {
        guard let session, let root = currentRoot, !urls.isEmpty else { return }
        let directory = destination ?? path
        await runTransfer(title: "Uploading to \(root.title)") { report in
            try await session.upload(urls, root: root, intoDirectory: directory, progress: report)
        }
        await reload()
    }

    // MARK: Delete / rename / new folder

    func requestDelete(ids: Set<RemoteItem.ID>) {
        let chosen = items.filter { ids.contains($0.id) }
        guard !chosen.isEmpty else { return }
        pendingDelete = chosen
    }

    func confirmDelete(_ chosen: [RemoteItem]) async {
        guard let session, let root = currentRoot, !chosen.isEmpty else { return }
        pendingDelete = nil
        await runTransfer(title: "Deleting from \(root.title)") { report in
            try await session.delete(chosen, root: root, progress: report)
        }
        await reload()
    }

    func beginRename(ids: Set<RemoteItem.ID>) {
        guard ids.count == 1, let item = items.first(where: { ids.contains($0.id) }) else { return }
        namePrompt = NamePrompt(kind: .rename(item), title: "Rename “\(item.name)”",
                                initialName: item.name, actionTitle: "Rename")
    }

    func beginNewFolder() {
        namePrompt = NamePrompt(kind: .newFolder, title: "New Folder",
                                initialName: "untitled folder", actionTitle: "Create")
    }

    func submit(_ prompt: NamePrompt, name: String) async {
        namePrompt = nil
        guard let session, let root = currentRoot else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains("/") else {
            errorMessage = "Names can’t be empty or contain “/”."
            return
        }

        var newSelection: String?
        do {
            switch prompt.kind {
            case .newFolder:
                let target = AFCClient.join(path, trimmed)
                try await session.makeDirectory(root: root, path: target)
                newSelection = target
            case .rename(let item):
                guard trimmed != item.name else { return }
                try await session.rename(item, to: trimmed, root: root)
                let parent = (item.path as NSString).deletingLastPathComponent
                newSelection = AFCClient.join(parent.isEmpty ? "/" : parent, trimmed)
            }
        } catch {
            errorMessage = error.localizedDescription
        }
        await reload()
        if let newSelection, items.contains(where: { $0.id == newSelection }) {
            selection = [newSelection]
        }
    }

    // MARK: Progress plumbing

    private func runTransfer(title: String,
                             work: (_ report: @escaping ProgressReport) async throws -> Void) async {
        transfer = Transfer(title: title)
        let report: ProgressReport = { [weak self] name, fraction in
            Task { @MainActor in
                self?.transfer?.detail = name
                self?.transfer?.fraction = fraction
            }
        }
        do { try await work(report) }
        catch { errorMessage = error.localizedDescription }
        transfer = nil
    }
}
