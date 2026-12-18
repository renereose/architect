import SwiftUI
import AppKit

/// Settings › Plugins: what is installed and from where, what each adds, a switch each, updates, removal, and the
/// trust prompt for a project's plugins. Laid out like the generated sections: a line of text, the two main actions
/// (the rest in a menu), then cards of rows. Self-contained: it works on `PluginManager.shared`.
struct PluginsSettingsView: View {
    private var manager: PluginManager { .shared }
    @State private var installing = false
    @State private var browsing = false
    @State private var review: PluginReview?
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            Text("Plugins add themes, file icons, languages, snippets, settings, shortcuts, commands and panels, as plain files.")
                .font(.ui(.body)).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: Space.s) {
                Button("Install from Git URL…") { installing = true }.buttonStyle(ArchButton(primary: true))
                Button("Browse…") { browsing = true }.buttonStyle(ArchButton()).help("The public list of plugins, loaded when you open it")
                Menu {
                    Button("Add Local Folder…", action: addFolder).help("Links a folder you are working on")
                    Button("Reload All", action: manager.reload).help("Reads every plugin again")
                    Divider()
                    Button("Export My Setup as a Plugin…", action: manager.exportWithPanel)
                        .help("Your own themes, shortcuts and changed settings, as a plugin folder you can share")
                    Button("Show Plugins Folder") { NSWorkspace.shared.open(manager.folder) }
                } label: {
                    Image(systemName: "ellipsis").font(.ui(.body, .semibold))
                }
                .menuStyle(.button).buttonStyle(ArchButton()).menuIndicator(.hidden).fixedSize()
                .help("Add a local folder, reload, export your setup").accessibilityLabel("More plugin actions")
                Spacer(minLength: 0)
            }
            let own = manager.plugins.filter { $0.scope == .user }
            heading("Yours")
            if own.isEmpty {
                Text("None yet. Install one from a Git URL, or add a folder with a plugin.json.")
                    .font(.ui(.body)).foregroundStyle(Theme.secondary)
            } else {
                card(own)
            }
            ForEach(manager.projects) { project in
                let list = manager.plugins.filter { $0.scope == .project(project.id) }
                if !list.isEmpty {
                    VStack(alignment: .leading, spacing: Space.xs) {
                        heading(project.name)
                        Text("In this project's .architect/plugins. Off until you trust them; trust is kept on this Mac, not in the project.")
                            .font(.ui(.caption)).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.top, Space.s)
                    card(list)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .sheet(isPresented: $installing) { PluginInstallSheet() }
        .sheet(isPresented: $browsing) { PluginBrowseSheet() }
        .sheet(item: $review) { r in PluginReviewSheet(review: r) { review = nil } }
        .alert("That did not work", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(problem ?? "") }
    }

    private func heading(_ s: String) -> some View {
        Text(s).font(.ui(.body, .semibold)).foregroundStyle(Theme.secondary).padding(.top, Space.xs)
    }

    /// Rows on one card with a hairline between them, as `SettingsGroup` draws the generated ones.
    private func card(_ list: [Plugin]) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(list.enumerated()), id: \.element.id) { i, p in
                if i > 0 { Rectangle().fill(Theme.line).frame(height: 1).padding(.leading, Space.l) }
                PluginRow(plugin: p, review: { review = $0 }, fail: { problem = $0 })
            }
        }
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Radius.l))
        .overlay(RoundedRectangle(cornerRadius: Radius.l).strokeBorder(Theme.line, lineWidth: 1).allowsHitTesting(false))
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
