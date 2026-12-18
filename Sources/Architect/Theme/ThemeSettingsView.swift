import SwiftUI
import AppKit

/// The Themes part of Settings › Appearance: a gallery of the themes, import and export, and the colors of the
/// selected one, which can be changed when it is a custom theme. Every change shows in the whole app at once.
struct ThemeSettingsView: View {
    private let themes = Preferences.shared
    @State private var deleting = false
    @State private var importProblem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xl) {
            gallery(Palette.builtIn, heading: nil)
            if !themes.custom.isEmpty { gallery(themes.custom, heading: "Yours") }
            // A plugin's themes under its title; they cannot be edited, only duplicated.
            let sources = themes.pluginThemes.compactMap(\.source).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
            ForEach(sources, id: \.self) { source in gallery(themes.pluginThemes.filter { $0.source == source }, heading: source) }
            HStack(spacing: Space.m) {
                Button("New Theme", action: themes.duplicate).help("Starts as a copy of the selected theme")
                Button("Import…", action: importTheme).help("A theme exported from Architect, an iTerm2 .itermcolors file or a Ghostty theme")
                Button("Export…", action: exportTheme).help("Saves the selected theme as a JSON file")
                Spacer()
            }
            .buttonStyle(ArchButton())
            colors.id(themes.current.id)  // a color well must not carry over to another theme
        }
        .alert("The theme could not be imported", isPresented: Binding(get: { importProblem != nil }, set: { if !$0 { importProblem = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(importProblem ?? "") }
    }

    private func gallery(_ list: [Palette], heading: String?) -> some View {
        VStack(alignment: .leading, spacing: Space.m) {
            if let heading { Text(heading).font(.ui(.caption, .semibold)).foregroundStyle(Theme.secondary) }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150, maximum: 220), spacing: Space.l)], spacing: Space.l) {
                ForEach(list) { p in
                    let on = p.id == themes.current.id
                    Button { themes.select(p) } label: { ThemeTile(palette: p, selected: on) }
                        .buttonStyle(TileStyle(radius: Radius.l)).accessibilityLabel(p.name).accessibilityAddTraits(on ? .isSelected : [])
                }
            }
        }
    }

    private var colors: some View {
        let current = themes.current, custom = themes.isCustom(current.id)
        return VStack(alignment: .leading, spacing: Space.xl) {
            if custom {
                HStack(spacing: Space.m) {
                    TextField("Name", text: Binding(get: { current.name }, set: { new in themes.edit { $0.name = new } })).archField()
                        .accessibilityLabel("Theme name")
                    Picker("Appearance", selection: Binding(get: { current.dark }, set: { new in themes.edit { $0.dark = new } })) {
                        Text("Dark").tag(true)
                        Text("Light").tag(false)
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                    .help("How menus, system controls and web pages look")
                    Button("Delete", role: .destructive) { deleting = true }.buttonStyle(ArchButton())
                        .confirmationDialog("Delete the theme \"\(current.name)\"?", isPresented: $deleting) {
                            Button("Delete", role: .destructive, action: themes.deleteCurrent)
                        } message: { Text("This can't be undone.") }
                }
            } else {
                HStack {
                    Text(current.name).font(.ui(.title, .semibold)).foregroundStyle(Theme.primary)
                    Spacer()
                    Text(current.source.map { "From the plugin \($0). Make a new theme from it to change colors." } ?? "Built in. Make a new theme from it to change colors.").font(.ui(.body)).foregroundStyle(Theme.secondary)
                }
                .frame(height: Height.control)
            }
            ForEach(Self.groups, id: \.title) { group in
                VStack(alignment: .leading, spacing: Space.m) {
                    Text(group.title).font(.ui(.body, .semibold)).foregroundStyle(Theme.secondary)
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: Space.xxl), GridItem(.flexible())], spacing: Space.s) {
                        ForEach(group.slots, id: \.slot) { slot, label in ColorSlotRow(slot: slot, label: label, editable: custom) }
                    }
                }
            }
        }
    }

    private func exportTheme() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = (themes.current.name.isEmpty ? "Theme" : themes.current.name) + ".json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try ThemeFiles.export(themes.current).write(to: url, options: .atomic) } catch { importProblem = error.localizedDescription }
    }

    /// Any file: a Ghostty theme usually has no extension.
    private func importTheme() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.message = "Choose a theme exported from Architect, an iTerm2 .itermcolors file or a Ghostty theme."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let imported = try ThemeFiles.read(Data(contentsOf: url), name: url.deletingPathExtension().lastPathComponent)
            themes.duplicate()  // a new custom theme, selected, then made the imported one
            themes.edit { p in let id = p.id; p = imported; p.id = id }
        } catch {
            importProblem = "\(url.lastPathComponent): \(error.localizedDescription)"
        }
    }

    static let groups: [(title: String, slots: [(slot: Palette.Slot, label: String)])] = [
        ("Surfaces", [(.window, "Window"), (.bg, "Panels, terminal, code"), (.card, "Cards"), (.inset, "Text fields"),
                      (.line, "Borders"), (.selected, "Selected rows"), (.focus, "Focused border")]),
        ("Text", [(.primary, "Titles"), (.text, "Body, terminal, code"), (.secondary, "Small text")]),
        ("Accent and status, also in the terminal", [(.accent, "Accent"), (.error, "Red"), (.orange, "Orange"), (.yellow, "Yellow"),
                                                    (.green, "Green"), (.teal, "Teal"), (.blue, "Blue"), (.purple, "Purple")]),
        ("Code", [(.keyword, "Keywords"), (.string, "Strings"), (.number, "Numbers"), (.type, "Types"), (.tag, "Tags and JSON keys"),
                  (.attribute, "Attributes"), (.comment, "Comments, line numbers"), (.selection, "Selection")]),
    ]
}
