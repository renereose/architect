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
            VStack(alignment: .leading, spacing: Space.xxl) {
                if groups.isEmpty {
                    Text("No settings match “\(query)”.").font(.ui(.large)).foregroundStyle(Theme.secondary)
                        .frame(maxWidth: .infinity).padding(.top, Space.xxxl)
                }
                ForEach(groups) { group in
                    VStack(alignment: .leading, spacing: Space.m) {
                        Button { open(group.section.id) } label: {
                            Label(group.section.title, systemImage: group.section.icon).font(.ui(.body, .semibold))
                                .foregroundStyle(Theme.secondary)
                        }
                        .buttonStyle(LinkStyle()).help("Open \(group.section.title)")
                        ForEach(group.panes) { pane in
                            Button { open(group.section.id) } label: {
                                HStack(spacing: Space.m) {
                                    Image(systemName: pane.icon).foregroundStyle(Theme.secondary).frame(width: 18)
                                    Text(pane.title).font(.ui(.large, .medium)).foregroundStyle(Theme.primary)
                                    Spacer()
                                    Text("Open in \(group.section.title)").font(.ui(.body)).foregroundStyle(Theme.secondary)
                                    Image(systemName: "chevron.right").font(.ui(.caption)).foregroundStyle(Theme.secondary)
                                }
                                .padding(.horizontal, Space.l).frame(height: 40)
                                .background(Theme.card, in: RoundedRectangle(cornerRadius: Radius.l))
                                .overlay(RoundedRectangle(cornerRadius: Radius.l).strokeBorder(Theme.line, lineWidth: 1))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(TileStyle(radius: Radius.l)).accessibilityLabel("\(pane.title), open in \(group.section.title)")
                        }
                        if !group.settings.isEmpty { SettingsGroup(settings: group.settings, project: project) }
                    }
                }
            }
            .padding(Space.xxl)
            .frame(maxWidth: 760, alignment: .leading).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
