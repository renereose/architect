import SwiftUI

/// What a plugin adds and would run, shown before it is installed, added, updated or trusted, or allowed commands.
/// The commands are listed with their exact shell lines; they run only if the owner ticks the box under them. Each
/// permission it asks for has a box too: only what is ticked is granted.
struct PluginReviewSheet: View {
    let review: PluginReview
    let done: () -> Void
    @State private var allow: Bool
    /// The permissions ticked, terminal:run aside (that is `allow`).
    @State private var grants: Set<String>
    @State private var replace = false
    @State private var busy = false
    @State private var problem: String?
    private var manager: PluginManager { .shared }

    init(review: PluginReview, done: @escaping () -> Void) {
        self.review = review
        self.done = done
        // Ticked only for what was granted before (an update that keeps terminal:run, or allowing more lines): a
        // permission that is new is never granted without the owner ticking it.
        let had = review.existing.map { PluginManager.shared.state[$0.id]?.granted?.contains("terminal:run") == true } ?? false
        let now = Set(PluginManager.shared.state[review.plugin.id]?.granted ?? [])
        var allow = false, grants: Set<String> = []
        switch review.kind {
        case .allow: allow = true; grants = now
        case .update: allow = had; grants = now
        case .permissions: allow = now.contains("terminal:run"); grants = now
        default: break
        }
        _allow = State(initialValue: allow)
        _grants = State(initialValue: grants.subtracting(["terminal:run"]))
    }

    private var p: Plugin { review.plugin }
    private var m: PluginManifest { p.manifest ?? PluginManifest(name: p.name) }
    private var oldPermissions: [String] { review.existing?.manifest?.permissions ?? [] }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(heading).font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.primary)
                        Text(byline).font(.system(size: 12)).foregroundStyle(Theme.secondary)
                        if !m.description.isEmpty { Text(m.description).font(.system(size: 12)).foregroundStyle(Theme.terminalText) }
                        if !m.homepage.isEmpty { Text(m.homepage).font(.system(size: 11)).foregroundStyle(Theme.blue).textSelection(.enabled) }
                    }
                    if case .trust = review.kind {
                        note("Trusting lets this plugin from the project add its themes, icons, languages, snippets, settings and shortcuts. Its commands run only if you also allow them below.")
                    }
                    if !isUpdate { section("Adds") { Text(p.counts).font(.system(size: 12)).foregroundStyle(Theme.terminalText) } }
                    section("Asks for") {
                        if m.permissions.isEmpty { Text("Nothing").font(.system(size: 12)).foregroundStyle(Theme.terminalText) }
                        ForEach(m.permissions, id: \.self) { perm in
                            HStack(spacing: 6) {
                                if let on = tick(perm) {
                                    Toggle(isOn: on) { Text(perm).font(.system(size: 12, design: .monospaced)).foregroundStyle(Theme.terminalText) }
                                        .toggleStyle(.checkbox)
                                } else {
                                    Text(perm).font(.system(size: 12, design: .monospaced)).foregroundStyle(Theme.terminalText)
                                }
                                Text(meaning(perm)).font(.system(size: 12)).foregroundStyle(Theme.secondary)
                                if isUpdate, !oldPermissions.contains(perm) { Text("New").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.accent) }
                            }
                        }
                        if isUpdate {
                            ForEach(oldPermissions.filter { !m.permissions.contains($0) }, id: \.self) { perm in
                                Text("No longer asks for \(perm)").font(.system(size: 12)).foregroundStyle(Theme.secondary)
                            }
                        }
                    }
                    if m.permissions.contains(where: PluginManifest.known.contains) {
                        note("Only what you tick is granted. You can change it later in Settings › Plugins.")
                    }
                    if !panels.isEmpty {
                        section("Panels") {
                            ForEach(panels, id: \.id) { panel in
                                Label("\(place(panel.place)) · \(panel.title)", systemImage: panel.icon)
                                    .font(.system(size: 12)).foregroundStyle(Theme.terminalText)
                            }
                            note("Web pages from the plugin's folder, shut in: no network unless granted above, no other files, no windows.")
                        }
                    }
                    if !p.commands.isEmpty { commands }
                    if !p.keys.isEmpty {
                        section("Shortcuts it sets (yours in Settings win)") {
                            ForEach(p.keys.sorted(by: { $0.key < $1.key }), id: \.key) { id, keys in
                                Text("\(id)  \(keys.isEmpty ? "no shortcut" : Shortcut(keys)?.display ?? keys)")
                                    .font(.system(size: 12, design: .monospaced)).foregroundStyle(Theme.terminalText)
                            }
                        }
                    }
                    if !p.problems.isEmpty {
                        section("Left out") {
                            ForEach(p.problems, id: \.self) { Text($0).font(.system(size: 11)).foregroundStyle(Theme.yellow) }
                        }
                    }
                }
                .padding(20)
            }
            VStack(alignment: .leading, spacing: 8) {
                if review.existing != nil, !isUpdate {
                    Toggle("Replace the installed \(p.name)", isOn: $replace).font(.system(size: 12))
                }
                if let problem { Text(problem).font(.system(size: 12)).foregroundStyle(Theme.error) }
                HStack {
                    Spacer()
                    if busy { ProgressView().controlSize(.small) }
                    Button("Cancel") { manager.cancel(review); done() }.buttonStyle(ArchButton()).keyboardShortcut(.cancelAction)
                    Button(action: confirm) { Text(confirmTitle) }.buttonStyle(ArchButton(primary: true))
                        .disabled(busy || (review.existing != nil && !isUpdate && !replace))
                }
            }
            .padding(16).background(Theme.window)
        }
        .frame(width: 560, height: 520)
        .background(Theme.bg)
    }

    private var commands: some View {
        section("Commands") {
            ForEach(p.commands, id: \.id) { c in
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(c.title) · \(place(c.place))" + (c.keys.flatMap { Shortcut($0)?.display }.map { " · " + $0 } ?? ""))
                        .font(.system(size: 12)).foregroundStyle(Theme.terminalText)
                    Text(c.run).font(.system(size: 11, design: .monospaced)).foregroundStyle(Theme.primary).textSelection(.enabled)
                        .padding(6).frame(maxWidth: .infinity, alignment: .leading).background(Theme.inset, in: RoundedRectangle(cornerRadius: 5))
                }
            }
            if m.permissions.contains("terminal:run") {
                Toggle("Allow it to run these commands, exactly as shown", isOn: $allow).font(.system(size: 12)).padding(.top, 4)
                Text("They run as you, with your files and your network, when you pick one. A command whose line changes later asks again.")
                    .font(.system(size: 11)).foregroundStyle(Theme.secondary)
            } else {
                note("It does not ask for terminal:run, so these commands stay off.")
            }
        }
    }

    private var isUpdate: Bool { if case .update = review.kind { true } else { false } }

    /// An update's are only in its manifest: nothing else of it is read before the owner agrees.
    private var panels: [PluginPanel] {
        p.panels.isEmpty ? m.extra["panels"].flatMap { try? Plugin.parsePanels($0) } ?? [] : p.panels
    }

    /// The box for a permission the app knows. terminal:run has its box under the commands when there are any.
    private func tick(_ perm: String) -> Binding<Bool>? {
        guard PluginManifest.known.contains(perm) else { return nil }
        if perm == "terminal:run" { return p.commands.isEmpty ? $allow : nil }
        return Binding(get: { grants.contains(perm) }, set: { if $0 { grants.insert(perm) } else { grants.remove(perm) } })
    }

    private var heading: String {
        switch review.kind {
        case .install: "Install \(m.title)?"
        case .link: "Add \(m.title) from a folder?"
        case .update: "Update \(m.title)?"
        case .trust: "Trust \(m.title) for this project?"
        case .allow: "Allow \(m.title) to run commands?"
        case .permissions: "Permissions of \(m.title)"
        }
    }

    private var byline: String {
        let version = isUpdate ? "Version \(review.existing?.manifest?.version ?? "?") → \(m.version.isEmpty ? "?" : m.version)"
            : m.version.isEmpty ? "No version" : "Version \(m.version)"
        return version + (m.author.isEmpty ? "" : " · by \(m.author)") + " · \(m.name)"
    }

    private var confirmTitle: String {
        switch review.kind {
        case .install: "Install"
        case .link: "Add"
        case .update: "Update"
        case .trust: "Trust"
        case .allow: allow ? "Allow" : "Don't Allow"
        case .permissions: "Save"
        }
    }

    private func meaning(_ permission: String) -> String {
        switch permission {
        case "terminal:run": p.commands.isEmpty ? "its panels may ask to run a line in a new terminal; you are asked each time" : "runs the shell lines listed below"
        case "tasks:read": "reads this project's tasks, and hears when one changes"
        case "tasks:write": "adds tasks and changes their status, under its own name"
        case "files:read": "opens the project's files in the Code tab, and hears when one is saved"
        case "network": "lets its panels reach the internet"
        default: "unknown to this version; never granted"
        }
    }

    private func place(_ p: PluginPanel.Place) -> String {
        switch p {
        case .tab: "Tab"
        case .overview: "Overview card"
        case .terminal: "Terminal button"
        }
    }

    private func place(_ p: PluginCommand.Place) -> String {
        switch p {
        case .terminal: "in a new terminal"
        case .split: "in a new terminal to the right"
        case .background: "in the background, output in a sheet"
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.secondary)
            content()
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.system(size: 12)).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
    }

    private func confirm() {
        busy = true
        Task {
            problem = await manager.confirm(review, allow: allow, replace: replace, grant: grants)
            busy = false
            if problem == nil { done() }
        }
    }
}
