import SwiftUI

/// What a folder of a paired computer is asked for.
struct FolderChoice: Identifiable {
    let id = UUID()
    let title: String, button: String
    /// What it throws is shown, and the owner can choose again.
    let chosen: @MainActor (String) async throws -> Void
}

/// Chooses a folder of a paired computer: macOS' own panel can't show them.
struct FolderPicker: View {
    let computer: RemoteComputer
    let choice: FolderChoice
    @Environment(\.dismiss) private var dismiss
    @State private var path = ""
    @State private var parent: String?
    @State private var folders: [String] = []
    @State private var typed = ""
    @State private var busy = true
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            Text(choice.title).font(.ui(.display, .semibold)).foregroundStyle(Theme.primary)
            HStack(spacing: Space.s) {
                IconButton("arrow.up", "The folder above") { if let parent { go(parent) } }.disabled(parent == nil || busy)
                TextField("Folder on \(computer.name)", text: $typed).font(.mono(.body)).archField().onSubmit { go(typed) }
                    .accessibilityLabel("Folder on \(computer.name)")
            }
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(folders, id: \.self) { name in
                        HStack(spacing: Space.s) {
                            FileIcon(name: name, folder: true, open: false)
                            Text(name).foregroundStyle(Theme.primary).lineLimit(1)
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right").font(.ui(.tiny, .semibold)).foregroundStyle(Theme.secondary)
                        }
                        .padding(.horizontal, Space.m).frame(height: Height.control)
                        .hoverRow().keyRow { go(inside(name)) }
                    }
                }
                .padding(Space.s)
            }
            .frame(height: 280).background(Theme.bg, in: RoundedRectangle(cornerRadius: Radius.m))
            .overlay { if folders.isEmpty, !busy { Text("No folders in here").foregroundStyle(Theme.secondary) } }
            if let problem { Text(problem).foregroundStyle(Theme.error).textSelection(.enabled) }
            HStack {
                if busy { ProgressView().controlSize(.small) }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(choice.button, action: choose).buttonStyle(ArchButton(primary: true)).disabled(busy || path.isEmpty)
            }
        }
        .font(.ui(.body)).padding(Space.xxl).frame(width: 560).background(Theme.window)
        .buttonStyle(ArchButton())
        .task { await look(nil) }
    }

    /// The parent of the drives has no path: they are whole paths themselves.
    private func inside(_ name: String) -> String {
        path.isEmpty || path.hasSuffix("/") || path.hasSuffix(#"\"#) ? path + name : path + (path.contains(#"\"#) ? #"\"# : "/") + name
    }

    private func go(_ to: String) { Task { await look(to) } }

    private func look(_ at: String?) async {
        busy = true
        defer { busy = false }
        do {
            let r = try await computer.far.ask("folders", ["path": at as Any? ?? NSNull()]) as? [String: Any] ?? [:]
            path = r["path"] as? String ?? ""
            parent = r["parent"] as? String
            folders = r["folders"] as? [String] ?? []
            typed = path
            problem = nil
        } catch { problem = error.localizedDescription }
    }

    private func choose() {
        busy = true
        problem = nil
        Task {
            defer { busy = false }
            do {
                if typed != path { await look(typed); if problem != nil { return } }
                try await choice.chosen(path)
                dismiss()
            } catch { problem = error.localizedDescription }
        }
    }
}
