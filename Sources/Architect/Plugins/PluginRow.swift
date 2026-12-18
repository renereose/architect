import SwiftUI
import AppKit

/// One plugin in Settings › Plugins: what it is, where it comes from, what it adds, what went wrong, and its actions.
struct PluginRow: View {
    let plugin: Plugin
    let review: (PluginReview) -> Void
    let fail: (String) -> Void
    @State private var checking = false
    @State private var upToDate = false
    @State private var removing = false
    private var manager: PluginManager { .shared }

    private var trusted: Bool { manager.state[plugin.id]?.trusted == true }
    private var isProject: Bool { plugin.scope != .user }
    private var waiting: Int { manager.asksToRun(plugin) ? plugin.commands.count - manager.allowed(plugin).count : 0 }
    /// The permissions it asks for that the app knows, and of those the ones not granted.
    private var asked: [String] { (plugin.manifest?.permissions ?? []).filter(PluginManifest.known.contains) }
    private var notGranted: [String] { asked.filter { !(manager.state[plugin.id]?.granted ?? []).contains($0) } }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(plugin.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.primary)
                    if let v = plugin.manifest?.version, !v.isEmpty { Text(v).font(.system(size: 11)).foregroundStyle(Theme.secondary) }
                    Text(source).font(.system(size: 11)).foregroundStyle(Theme.secondary)
                }
                if let d = plugin.manifest?.description, !d.isEmpty {
                    Text(d).font(.system(size: 12)).foregroundStyle(Theme.terminalText).fixedSize(horizontal: false, vertical: true)
                }
                if plugin.manifest != nil {
                    Text(plugin.counts + (manager.allowed(plugin).isEmpty ? "" : " · commands allowed"))
                        .font(.system(size: 11)).foregroundStyle(Theme.secondary)
                }
                if !notGranted.isEmpty {
                    Text("Not granted: " + notGranted.joined(separator: ", ")).font(.system(size: 11)).foregroundStyle(Theme.secondary)
                }
                ForEach(plugin.problems + (manager.notes[plugin.id] ?? []), id: \.self) { line in
                    Label(line, systemImage: "exclamationmark.triangle").font(.system(size: 11))
                        .foregroundStyle(plugin.manifest == nil ? Theme.error : Theme.yellow).fixedSize(horizontal: false, vertical: true)
                }
                actions.padding(.top, 4)
            }
            Spacer(minLength: 0)
            if plugin.manifest != nil, !isProject || trusted {
                Toggle("On", isOn: Binding(get: { manager.isOn(plugin) }, set: { manager.setOn(plugin, $0) }))
                    .toggleStyle(.switch).labelsHidden().controlSize(.small).help("Turn it on or off")
            }
        }
        .padding(12)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.line, lineWidth: 1))
    }

    private var source: String {
        if isProject { return "In the project" }
        if plugin.linked { return "Linked folder" }
        return plugin.git ? "From Git" : "Folder"
    }

    @ViewBuilder private var actions: some View {
        HStack(spacing: 6) {
            if isProject, !trusted, plugin.manifest != nil {
                Button("Trust…") { review(PluginReview(kind: .trust, plugin: plugin, existing: nil)) }.buttonStyle(ArchButton(primary: true))
                    .help("See what it adds and runs, then turn it on for this project")
            }
            if waiting > 0, manager.isOn(plugin) {
                Button(waiting == 1 ? "Allow 1 Command…" : "Allow \(waiting) Commands…") {
                    review(PluginReview(kind: .allow, plugin: plugin, existing: nil))
                }.buttonStyle(ArchButton())
            }
            if !manager.allowed(plugin).isEmpty {
                Button("Disallow Commands") { manager.disallowCommands(plugin) }.buttonStyle(ArchButton())
            }
            if !asked.isEmpty, plugin.manifest != nil, !isProject || trusted {
                Button("Permissions…") { review(PluginReview(kind: .permissions, plugin: plugin, existing: nil)) }.buttonStyle(ArchButton())
                    .help("See what it asks for and change what it is granted")
            }
            if plugin.git {
                Button(checking ? "Checking…" : upToDate ? "Up to Date" : "Update", action: update).buttonStyle(ArchButton()).disabled(checking)
            }
            if !isProject {
                Button("Remove", role: .destructive) { removing = true }.buttonStyle(ArchButton())
                    .confirmationDialog("Remove \(plugin.title)?", isPresented: $removing) {
                        Button("Remove", role: .destructive) { if let why = manager.remove(plugin) { fail(why) } }
                    } message: {
                        Text(plugin.linked ? "Only the link goes; your folder stays as it is." : "Its folder goes to the Trash.")
                    }
            }
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([plugin.folder]) }.buttonStyle(ArchButton())
        }
    }

    private func update() {
        checking = true
        Task {
            let result = await manager.prepareUpdate(plugin)
            checking = false
            switch result {
            case .failure(let e): fail(e.description)
            case .success(nil): upToDate = true
            case .success(let r?): review(r)
            }
        }
    }
}
