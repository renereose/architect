import SwiftUI

/// What a search in the Settings window found, by section: panes as links to their section, settings as their rows,
/// to be changed right there.
struct SettingsSearchResults: View {
    let query: String
    let sections: [SettingsSection]
    let project: String?
    let open: (String) -> Void

    var body: some View {
        let groups = SettingsSearch.results(query, sections: sections, declarations: Preferences.shared.declarations,
                                            panes: SettingsPanes.shared.all, hidden: SettingsPanes.shared.handledKeys)
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                if groups.isEmpty {
                    Text("No settings match “\(query)”.").font(.system(size: 13)).foregroundStyle(Theme.secondary)
                        .frame(maxWidth: .infinity).padding(.top, 60)
                }
                ForEach(groups) { group in
                    VStack(alignment: .leading, spacing: 10) {
                        Button { open(group.section.id) } label: {
                            Label(group.section.title, systemImage: group.section.icon).font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Theme.secondary)
                        }
                        .buttonStyle(.plain).help("Open \(group.section.title)")
                        ForEach(group.panes) { pane in
                            Button { open(group.section.id) } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: pane.icon).foregroundStyle(Theme.secondary).frame(width: 18)
                                    Text(pane.title).font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.primary)
                                    Spacer()
                                    Text("Open in \(group.section.title)").font(.system(size: 12)).foregroundStyle(Theme.secondary)
                                    Image(systemName: "chevron.right").font(.system(size: 11)).foregroundStyle(Theme.secondary)
                                }
                                .padding(.horizontal, 14).frame(height: 40)
                                .background(Theme.card, in: RoundedRectangle(cornerRadius: 10))
                                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.line, lineWidth: 1))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain).accessibilityLabel("\(pane.title), open in \(group.section.title)")
                        }
                        if !group.settings.isEmpty { SettingsGroup(settings: group.settings, project: project) }
                    }
                }
            }
            .padding(24)
            .frame(maxWidth: 760, alignment: .leading).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
