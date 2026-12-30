import SwiftUI

/// One page of the welcome wizard. `settings` holds the rows of a page made from settings flagged with
/// `askedOnFirstRun`; the theme, Claude Code and projects pages have none.
struct WelcomeStep: Equatable {
    let id: String
    let title: String
    let detail: String
    var settings: [Setting] = []

    /// Theme, Claude Code, one page per section of flagged settings (in the order of their lowest flag, each sorted by
    /// its flag), then projects. Built from the declarations as they are, so a setting flagged anywhere, or declared at
    /// run time, gets asked without a change here.
    static func steps(_ declarations: [Setting]) -> [WelcomeStep] {
        let flagged = declarations.enumerated().compactMap { i, s in s.firstRun.map { (order: $0, index: i, setting: s) } }
            .sorted { ($0.order, $0.index) < ($1.order, $1.index) }.map(\.setting)
        var groups: [(section: String, settings: [Setting])] = []
        for s in flagged {
            let section = SettingsSection.id(for: s.section)
            if let i = groups.firstIndex(where: { $0.section == section }) { groups[i].settings.append(s) } else { groups.append((section, [s])) }
        }
        let asked = groups.map { g in
            let title = SettingsSection.title(of: g.section)
            return WelcomeStep(id: "settings." + g.section, title: title,
                               detail: "A few choices to start with. These and more are in Settings › \(title) (⌘,).", settings: g.settings)
        }
        return [
            WelcomeStep(id: "theme", title: "Pick a theme", detail: "It colors the app, the terminals and the code editor. Make your own later in Settings (⌘,)."),
            WelcomeStep(id: "claude", title: "Work with Claude Code", detail: "Architect is made to run next to it."),
        ] + asked + [
            WelcomeStep(id: "projects", title: "Add your projects", detail: "Each folder gets its own terminals, tasks, code editor and browser."),
        ]
    }
}

/// The first-run wizard: theme, Claude Code, the settings flagged to be asked, projects. Every choice applies at once
/// and is in Settings or the sidebar later, so it can be left at any step. Help > Welcome to Architect opens it again.
struct WelcomeView: View {
    @EnvironmentObject private var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var step = 0
    @State private var picking = false
    @State private var adding: NewProjects?
    /// Only the ones added here are listed, with a button to take them back.
    @State private var added: [Project.ID] = []

    var body: some View {
        let steps = WelcomeStep.steps(Preferences.shared.declarations), page = steps[min(step, steps.count - 1)]
        VStack(alignment: .leading, spacing: 0) {
            Text(page.title).font(.ui(.display, .semibold)).foregroundStyle(Theme.primary)
            Text(page.detail).font(.ui(.large)).foregroundStyle(Theme.secondary).padding(.top, Space.xs)
            Group {
                switch page.id {
                case "theme": themes
                case "claude": ConnectClaudeView()
                case "projects": projects
                default: ScrollView { SettingsGroup(settings: page.settings, project: nil) }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).padding(.top, Space.xxl)
            HStack(spacing: Space.m) {
                HStack(spacing: Space.s) {
                    ForEach(steps.indices, id: \.self) { Circle().fill($0 == step ? Theme.accent : Theme.selected).frame(width: 7, height: 7) }
                }
                .accessibilityElement().accessibilityLabel("Step \(step + 1) of \(steps.count)")
                Spacer()
                if step == 0 { Button("Skip") { dismiss() }.keyboardShortcut(.cancelAction) } else { Button("Back") { step -= 1 } }
                let last = step >= steps.count - 1
                Button(last ? "Start" : "Next") { if last { dismiss() } else { step += 1 } }
                    .buttonStyle(ArchButton(primary: true)).keyboardShortcut(.defaultAction)
            }
            .buttonStyle(ArchButton())
        }
        .padding(Space.xxl)
        .frame(width: 620, height: 470)
        .background(Theme.bg)
        .fileImporter(isPresented: $picking, allowedContentTypes: [.folder], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { adding = NewProjects(urls, in: store) }
        }
        .sheet(item: $adding) { AddProjectView(new: $0) { added += $0 } }
    }

    private var themes: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Space.l), count: 3), spacing: Space.l) {
            ForEach(Palette.builtIn) { p in
                let on = p.id == Preferences.shared.current.id
                Button { Preferences.shared.select(p) } label: { ThemeTile(palette: p, selected: on) }
                    .buttonStyle(TileStyle(radius: Radius.l)).accessibilityLabel(p.name).accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }

    private var projects: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            ScrollView {
                VStack(spacing: Space.s) {
                    ForEach(store.projects.filter { added.contains($0.id) }) { p in
                        HStack(spacing: Space.m) {
                            Image(systemName: "folder.fill").foregroundStyle(Theme.secondary)
                            Text(p.name).font(.ui(.large, .medium)).foregroundStyle(Theme.primary)
                            Text(p.path.abbreviatingHome).font(.ui(.body)).foregroundStyle(Theme.secondary).lineLimit(1).truncationMode(.middle)
                            Spacer(minLength: 0)
                            IconButton("xmark", "Take \(p.name) off the list") { added.removeAll { $0 == p.id }; store.removeProject(p.id) }
                        }
                        .padding(.leading, Space.m).padding(.trailing, Space.xs).frame(height: Height.bar)
                        .background(Theme.card, in: RoundedRectangle(cornerRadius: Radius.m))
                    }
                }
            }
            .overlay {
                if added.isEmpty {
                    Text("No folders added yet. You can also do this later with + in the sidebar.").font(.ui(.large)).foregroundStyle(Theme.secondary)
                }
            }
            Button("Add folders…") { picking = true }.buttonStyle(ArchButton())
        }
        .padding(.bottom, Space.l)
    }
}
