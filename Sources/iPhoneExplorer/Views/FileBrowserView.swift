import SwiftUI
import UniformTypeIdentifiers

struct FileBrowserView: View {
    @EnvironmentObject private var vm: ExplorerViewModel

    var body: some View {
        VStack(spacing: 0) {
            breadcrumbBar
            Divider()

            // Cell views must not participate in hit testing. A gesture on the name
            // (drag or drop) consumes the click, so the row never selects and a
            // double-click never becomes the table's primary action. Dragging a row
            // out, and dropping onto a folder, are attached to the row instead.
            Table(of: RemoteItem.self, selection: $vm.selection) {
                TableColumn("Name") { item in
                    nameCell(item)
                }
                TableColumn("Date Modified") { item in
                    Text(item.modifiedText)
                        .foregroundStyle(.secondary)
                        .allowsHitTesting(false)
                }
                .width(min: 120, ideal: 160)
                TableColumn("Size") { item in
                    Text(item.sizeText)
                        .foregroundStyle(.secondary)
                        .allowsHitTesting(false)
                }
                .width(min: 70, ideal: 90)
            } rows: {
                ForEach(vm.items) { item in
                    TableRow(item)
                        .itemProvider { vm.dragProvider(for: item) }
                        .dropDestination(for: URL.self) { urls in
                            // A folder row receives the files; a file row uploads into the open folder.
                            let destination = item.isDirectory ? item.path : nil
                            Task { await vm.upload(urls, to: destination) }
                        }
                }
            }
            .contextMenu(forSelectionType: RemoteItem.ID.self) { ids in
                if ids.isEmpty {
                    Button("New Folder") { vm.beginNewFolder() }
                    Button("Upload…") { Task { await vm.chooseFilesToUpload() } }
                } else {
                    Button("Download…") { Task { await vm.download(ids: ids) } }
                    Divider()
                    if ids.count == 1 {
                        Button("Rename…") { vm.beginRename(ids: ids) }
                    }
                    Button("Delete…", role: .destructive) { vm.requestDelete(ids: ids) }
                }
            } primaryAction: { ids in
                Task { await vm.open(ids: ids) }
            }
            .onDeleteCommand { vm.requestDelete(ids: vm.selection) }
            .overlay {
                if vm.isLoading && vm.items.isEmpty {
                    ProgressView()
                } else if !vm.isLoading && vm.items.isEmpty {
                    Text("This folder is empty").foregroundStyle(.secondary)
                }
            }

            if let transfer = vm.transfer {
                Divider()
                transferBar(transfer)
            }
        }
        // Dropping files anywhere in the window uploads them to the folder being shown.
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in handleDrop(providers, into: nil) }
        .toolbar {
            ToolbarItemGroup {
                Button { Task { await vm.reload() } } label: { Label("Refresh", systemImage: "arrow.clockwise") }

                Button { vm.beginNewFolder() } label: { Label("New Folder", systemImage: "folder.badge.plus") }
                    .keyboardShortcut("n", modifiers: [.command, .shift])
                    .help("Create a folder here")

                Button { Task { await vm.chooseFilesToUpload() } } label: {
                    Label("Upload", systemImage: "square.and.arrow.up")
                }
                .help("Copy files from your Mac to this folder (or drop them onto the window)")

                Button { Task { await vm.download(ids: vm.selection) } } label: {
                    Label("Download", systemImage: "square.and.arrow.down")
                }
                .disabled(vm.selection.isEmpty)
                .help("Copy the selected items to your Mac (or drag one out to Finder)")

                Button { vm.beginRename(ids: vm.selection) } label: { Label("Rename", systemImage: "pencil") }
                    .disabled(vm.selection.count != 1)

                Button { vm.requestDelete(ids: vm.selection) } label: { Label("Delete", systemImage: "trash") }
                    .disabled(vm.selection.isEmpty)
            }
        }
    }

    // MARK: Rows

    private func nameCell(_ item: RemoteItem) -> some View {
        Label(item.name, systemImage: item.isDirectory ? "folder.fill" : "doc")
            .symbolRenderingMode(item.isDirectory ? .multicolor : .monochrome)
            .frame(maxWidth: .infinity, alignment: .leading)
            .allowsHitTesting(false)
    }

    // MARK: Pieces

    private var breadcrumbBar: some View {
        HStack(spacing: 6) {
            Button { Task { await vm.goUp() } } label: { Image(systemName: "chevron.up") }
                .disabled(!vm.canGoUp)
                .help("Up one level")

            ForEach(Array(crumbs.enumerated()), id: \.offset) { index, crumb in
                if index > 0 { Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary) }
                Button(crumb.title) { Task { await vm.navigate(to: crumb.path) } }
                    .buttonStyle(.plain)
                    .fontWeight(index == crumbs.count - 1 ? .semibold : .regular)
            }
            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private var crumbs: [(title: String, path: String)] {
        var result: [(title: String, path: String)] = [(vm.currentRoot?.title ?? "Root", "/")]
        var accumulated = ""
        for part in vm.path.split(separator: "/") {
            accumulated += "/" + part
            result.append((String(part), accumulated))
        }
        return result
    }

    private func transferBar(_ transfer: ExplorerViewModel.Transfer) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(transfer.title).font(.callout.weight(.medium))
                Text(transfer.detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            if let fraction = transfer.fraction {
                ProgressView(value: fraction).frame(width: 180)
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.bar)
    }

    private func handleDrop(_ providers: [NSItemProvider], into destination: String?) -> Bool {
        let group = DispatchGroup()
        let lock = NSLock()
        var urls: [URL] = []

        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            group.enter()
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                if let data = item as? Data, let url = URL(dataRepresentation: data, relativeTo: nil) {
                    lock.lock(); urls.append(url); lock.unlock()
                }
                group.leave()
            }
        }
        group.notify(queue: .main) {
            let dropped = urls
            Task { await vm.upload(dropped, to: destination) }
        }
        return true
    }
}
