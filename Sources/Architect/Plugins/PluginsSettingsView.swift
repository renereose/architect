import SwiftUI
import AppKit

/// Settings › Plugins: what is installed and from where, what each adds, a switch each, updates, removal, and the
/// trust prompt for a project's plugins. Self-contained: it works on `PluginManager.shared`.
struct PluginsSettingsView: View {
    private var manager: PluginManager { .shared }
    @State private var installing = false
    @State private var browsing = false
    @State private var review: PluginReview?
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text("Plugins add themes, file icons, languages, snippets, settings, shortcuts, commands and panels, as plain files.")
                    .font(.system(size: 12)).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("Reload", action: manager.reload).buttonStyle(ArchButton()).help("Reads every plugin again")
                Button("Browse…") { browsing = true }.buttonStyle(ArchButton()).help("The public list of plugins, loaded when you open it")
                Button("Add Local Folder…", action: addFolder).buttonStyle(ArchButton()).help("Links a folder you are working on")
                Button("Install from Git URL…") { installing = true }.buttonStyle(ArchButton(primary: true))
            }
            .padding(16)
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    heading("Yours")
                    let own = manager.plugins.filter { $0.scope == .user }
                    if own.isEmpty {
                        Text("None yet. Install one from a Git URL, or add a folder with a plugin.json.")
                            .font(.system(size: 12)).foregroundStyle(Theme.secondary).padding(.horizontal, 4)
                    }
                    ForEach(own) { row($0) }
                    ForEach(manager.projects) { project in
                        let list = manager.plugins.filter { $0.scope == .project(project.id) }
                        if !list.isEmpty {
                            heading(project.name).padding(.top, 10)
                            Text("In this project's .architect/plugins. Off until you trust them; trust is kept on this Mac, not in the project.")
                                .font(.system(size: 11)).foregroundStyle(Theme.secondary).padding(.horizontal, 4)
                            ForEach(list) { row($0) }
                        }
                    }
                }
                .padding(.horizontal, 16).padding(.bottom, 16)
            }
            HStack {
                Button("Export My Setup as a Plugin…", action: manager.exportWithPanel).buttonStyle(ArchButton())
                    .help("Your own themes, shortcuts and changed settings, as a plugin folder you can share")
                Button("Show Plugins Folder") { NSWorkspace.shared.open(manager.folder) }.buttonStyle(ArchButton())
                Spacer()
            }
            .padding(12).background(Theme.window)
        }
        .frame(maxWidth: .infinity, minHeight: 440)  // fills the Settings pane it is mounted in
        .background(Theme.bg)
        .sheet(isPresented: $installing) { PluginInstallSheet() }
        .sheet(isPresented: $browsing) { PluginBrowseSheet() }
        .sheet(item: $review) { r in PluginReviewSheet(review: r) { review = nil } }
        .alert("That did not work", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(problem ?? "") }
    }

    private func heading(_ s: String) -> some View {
        Text(s).font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.secondary).padding(.horizontal, 4)
    }

    private func row(_ p: Plugin) -> some View {
        PluginRow(plugin: p, review: { review = $0 }, fail: { problem = $0 })
    }

    private func addFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.message = "Choose a folder with a plugin.json. It is linked, not copied: Reload shows your edits."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        switch manager.prepareLink(url) {
        case .success(let r): review = r
        case .failure(let e): problem = e.description
        }
    }
}
