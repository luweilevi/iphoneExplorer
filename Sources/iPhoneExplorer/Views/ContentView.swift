import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var vm: ExplorerViewModel

    private var deleteTitle: String {
        let count = vm.pendingDelete?.count ?? 0
        return count == 1 ? "Delete this item?" : "Delete \(count) items?"
    }

    var body: some View {
        NavigationSplitView {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 200, ideal: 240)
        } detail: {
            if vm.isConnected {
                FileBrowserView()
            } else {
                EmptyStateView()
            }
        }
        .task { vm.startMonitoring() }
        .onChange(of: vm.selectedRootID) { _ in
            Task { await vm.openSelectedRoot() }
        }
        .alert(deleteTitle, isPresented: Binding(
            get: { vm.pendingDelete != nil },
            set: { if !$0 { vm.pendingDelete = nil } }
        ), presenting: vm.pendingDelete) { chosen in
            Button("Delete", role: .destructive) { Task { await vm.confirmDelete(chosen) } }
            Button("Cancel", role: .cancel) {}
        } message: { chosen in
            Text(chosen.count == 1
                 ? "“\(chosen[0].name)” will be removed from the iPhone right away. This can’t be undone."
                 : "These items will be removed from the iPhone right away. This can’t be undone.")
        }
        .sheet(item: $vm.namePrompt) { prompt in
            NameSheet(prompt: prompt) { name in
                Task { await vm.submit(prompt, name: name) }
            }
        }
        .alert("Something went wrong", isPresented: Binding(
            get: { vm.errorMessage != nil },
            set: { if !$0 { vm.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(vm.errorMessage ?? "")
        }
    }
}

struct SidebarView: View {
    @EnvironmentObject private var vm: ExplorerViewModel

    var body: some View {
        List(selection: $vm.selectedRootID) {
            if vm.isConnected {
                Section(vm.deviceName) {
                    ForEach(vm.mediaRoots) { root in
                        Label(root.title, systemImage: root.systemImage).tag(root.id)
                    }
                }
                if !vm.appRoots.isEmpty {
                    Section("Apps with file sharing") {
                        ForEach(vm.appRoots) { root in
                            Label(root.title, systemImage: root.systemImage).tag(root.id)
                        }
                    }
                }
            }
        }
        .listStyle(.sidebar)
    }
}

struct EmptyStateView: View {
    @EnvironmentObject private var vm: ExplorerViewModel

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "iphone.gen3")
                .font(.system(size: 56))
                .foregroundStyle(.secondary)
            Text(vm.statusMessage)
                .font(.title3)
                .multilineTextAlignment(.center)
            ProgressView().controlSize(.small)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct NameSheet: View {
    let prompt: NamePrompt
    let onSubmit: (String) -> Void

    @State private var text: String
    @FocusState private var focused: Bool
    @Environment(\.dismiss) private var dismiss

    init(prompt: NamePrompt, onSubmit: @escaping (String) -> Void) {
        self.prompt = prompt
        self.onSubmit = onSubmit
        _text = State(initialValue: prompt.initialName)
    }

    private var isValid: Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty && !trimmed.contains("/")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(prompt.title).font(.headline)
            TextField("Name", text: $text)
                .textFieldStyle(.roundedBorder)
                .focused($focused)
                .onSubmit(submit)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(prompt.actionTitle, action: submit)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!isValid)
            }
        }
        .padding(20)
        .frame(width: 380)
        .onAppear { focused = true }
    }

    private func submit() {
        guard isValid else { return }
        onSubmit(text)
        dismiss()
    }
}
