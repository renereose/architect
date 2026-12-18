import SwiftUI

/// One section on the right of the Settings window: its live previews, pinned at the top, then its custom panes and
/// its generated rows. A section with neither says what it will hold.
struct SettingsSectionView: View {
    let section: SettingsSection
    let project: String?
    let projectName: String?

    var body: some View {
        let panes = SettingsPanes.shared.panes(in: section.id)
        let rows = SettingsSearch.rows(in: section.id, of: Preferences.shared.declarations, hidden: SettingsPanes.shared.handledKeys)
        VStack(spacing: 0) {
            ForEach(panes.filter(\.pinned)) { pane in
                pane.view().padding(.horizontal, Space.xxl).padding(.top, Space.xl).padding(.bottom, Space.xs)
                    .frame(maxWidth: 760, alignment: .leading).frame(maxWidth: .infinity, alignment: .leading)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: Space.xxl) {
                    if let project, !rows.isEmpty { projectNote(project) }
                    ForEach(panes.filter { !$0.pinned }) { pane in
                        VStack(alignment: .leading, spacing: Space.m) {
                            HStack(spacing: Space.s) {
                                Label(pane.title, systemImage: pane.icon).font(.ui(.body, .semibold)).foregroundStyle(Theme.secondary)
                                if project != nil { Text("· the same in every project").font(.ui(.caption)).foregroundStyle(Theme.secondary) }
                            }
                            pane.view()
                        }
                    }
                    if !rows.isEmpty { SettingsGroup(settings: rows, project: project) }
                    if rows.isEmpty && panes.isEmpty { empty }
                }
                .padding(Space.xxl)
                .frame(maxWidth: 760, alignment: .leading).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func projectNote(_ project: String) -> some View {
        let problems = Preferences.shared.problems(project: project).filter { Preferences.shared.setting($0.key) == nil }
        return VStack(alignment: .leading, spacing: Space.xs) {
            Text("Values you set here are saved in \(projectName ?? "the project")/.architect/settings.json and win over yours. Rows marked This project override your setting.")
                .font(.ui(.body)).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
            ForEach(problems, id: \.self) { p in
                Label("\(p.key) \(p.reason).", systemImage: "exclamationmark.triangle.fill").font(.ui(.body)).foregroundStyle(Theme.error)
            }
        }
    }

    private var empty: some View {
        EmptyState(section.icon, section.blurb.isEmpty ? "Nothing to set here yet. Settings for \(section.title) will appear here." : section.blurb)
            .padding(.top, Space.xxl)
    }
}
