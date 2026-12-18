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
                pane.view().padding(.horizontal, 24).padding(.top, 18).padding(.bottom, 4)
                    .frame(maxWidth: 760, alignment: .leading).frame(maxWidth: .infinity, alignment: .leading)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    if let project, !rows.isEmpty { projectNote(project) }
                    ForEach(panes.filter { !$0.pinned }) { pane in
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 6) {
                                Label(pane.title, systemImage: pane.icon).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.secondary)
                                if project != nil { Text("· the same in every project").font(.system(size: 11.5)).foregroundStyle(Theme.secondary) }
                            }
                            pane.view()
                        }
                    }
                    if !rows.isEmpty { SettingsGroup(settings: rows, project: project) }
                    if rows.isEmpty && panes.isEmpty { empty }
                }
                .padding(24)
                .frame(maxWidth: 760, alignment: .leading).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func projectNote(_ project: String) -> some View {
        let problems = Preferences.shared.problems(project: project).filter { Preferences.shared.setting($0.key) == nil }
        return VStack(alignment: .leading, spacing: 4) {
            Text("Values you set here are saved in \(projectName ?? "the project")/.architect/settings.json and win over yours. Rows marked This project override your setting.")
                .font(.system(size: 12)).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
            ForEach(problems, id: \.self) { p in
                Label("\(p.key) \(p.reason).", systemImage: "exclamationmark.triangle.fill").font(.system(size: 12)).foregroundStyle(Theme.error)
            }
        }
    }

    private var empty: some View {
        VStack(spacing: 8) {
            Image(systemName: section.icon).font(.system(size: 26)).foregroundStyle(Theme.secondary)
            Text("Nothing to set here yet").font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.primary)
            Text(section.blurb.isEmpty ? "Settings for \(section.title) will appear here." : section.blurb)
                .font(.system(size: 12.5)).foregroundStyle(Theme.secondary).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity).padding(.top, 60)
    }
}
