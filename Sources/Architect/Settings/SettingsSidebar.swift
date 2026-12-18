import SwiftUI

/// The left column of the Settings window: a search field, then the sections. A section shows how many of its
/// settings are changed in the current scope, and a red dot when one of them has a problem. While searching, the
/// sections with matches stay lit.
struct SettingsSidebar: View {
    let sections: [SettingsSection]
    @Binding var selection: String
    @Binding var query: String
    let project: String?
    @FocusState private var searching: Bool

    var body: some View {
        let prefs = Preferences.shared, hidden = SettingsPanes.shared.handledKeys
        let found = Set(SettingsSearch.results(query, sections: sections, declarations: prefs.declarations, panes: SettingsPanes.shared.all, hidden: hidden).map(\.id))
        let problems = Set((project.map { prefs.problems(project: $0) } ?? prefs.problems).map(\.key))
        VStack(alignment: .leading, spacing: Space.m) {
            Color.clear.frame(height: Height.control).background(WindowDragArea())  // room for the window buttons
            search
            ScrollView {
                VStack(spacing: Space.xxs) {
                    ForEach(sections) { section in
                        let rows = SettingsSearch.rows(in: section.id, of: prefs.declarations, hidden: hidden)
                        // Shortcuts count one each: they are one setting, edited in the Keyboard pane.
                        let changed = rows.filter { prefs.isSet($0.key, project: project) }.count
                            + (project == nil && SettingsSection.id(for: Setting.keys.section) == section.id ? prefs[.keys].count : 0)
                        row(section, changed: changed, problem: rows.contains { problems.contains($0.key) },
                            dim: !query.isEmpty && !found.contains(section.id))
                    }
                }
            }
            .scrollIndicators(.never)
        }
        .padding(.horizontal, Space.m).padding(.bottom, Space.m)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Theme.window)
        .background {  // ⌘F, while the menus have no Find of their own
            Button("Search Settings") { searching = true }.keyboardShortcut("f").opacity(0).allowsHitTesting(false)
        }
        .onAppear { searching = true }
    }

    private var search: some View {
        HStack(spacing: Space.s) {
            Image(systemName: "magnifyingglass").font(.ui(.body)).foregroundStyle(Theme.secondary)
            TextField("Search settings", text: $query)
                .textFieldStyle(.plain).font(.ui(.large))
                .focused($searching)
                .onKeyPress(.escape) { query = ""; return .handled }
                .accessibilityLabel("Search settings")
            if !query.isEmpty {
                Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.secondary) }
                    .buttonStyle(IconStyle()).help("Clear the search (Escape)").accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, Space.m).frame(height: Height.control)
        .background(Theme.inset, in: RoundedRectangle(cornerRadius: Radius.m))
        .overlay(RoundedRectangle(cornerRadius: Radius.m).strokeBorder(searching ? Theme.focus : Theme.line, lineWidth: 1).allowsHitTesting(false))
    }

    private func row(_ section: SettingsSection, changed: Int, problem: Bool, dim: Bool) -> some View {
        let on = query.isEmpty && section.id == selection
        return Button { selection = section.id; query = "" } label: {
            HStack(spacing: Space.m) {
                Image(systemName: section.icon).font(.ui(.large)).frame(width: 18)
                    .foregroundStyle(on ? Theme.accent : Theme.secondary)
                Text(section.title).font(.ui(.large, on ? .semibold : .regular)).foregroundStyle(Theme.primary).lineLimit(1)
                Spacer(minLength: 0)
                if problem { Circle().fill(Theme.error).frame(width: 6, height: 6).help("A value in the file could not be used") }
                if changed > 0 {
                    Text("\(changed)").font(.ui(.caption, .medium).monospacedDigit()).foregroundStyle(Theme.secondary)
                        .help(project == nil ? "Changed from the default" : "Set for this project")
                }
            }
            .padding(.horizontal, Space.m).frame(height: Height.control)
            
            .opacity(dim ? 0.4 : 1)
        }
        .buttonStyle(RowStyle(selected: on))
        .accessibilityLabel(section.title + (changed > 0 ? ", \(changed) changed" : ""))
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}
