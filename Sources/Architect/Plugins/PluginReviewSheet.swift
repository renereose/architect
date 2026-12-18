import SwiftUI

/// What a plugin adds and would run, shown before it is installed, added, updated or trusted, or allowed commands.
/// The commands are listed with their exact shell lines; they run only if the owner ticks the box under them.
struct PluginReviewSheet: View {
    let review: PluginReview
    let done: () -> Void
    @State private var allow: Bool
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
        var allow = false
        switch review.kind {
        case .allow: allow = true
        case .update: allow = had
        default: break
        }
        _allow = State(initialValue: allow)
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
                                Text(perm).font(.system(size: 12, design: .monospaced)).foregroundStyle(Theme.terminalText)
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

    private var heading: String {
        switch review.kind {
        case .install: "Install \(m.title)?"
        case .link: "Add \(m.title) from a folder?"
        case .update: "Update \(m.title)?"
        case .trust: "Trust \(m.title) for this project?"
        case .allow: "Allow \(m.title) to run commands?"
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
        }
    }

    private func meaning(_ permission: String) -> String {
        permission == "terminal:run" ? "runs the shell lines listed below" : "unknown to this version; never granted"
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
            problem = await manager.confirm(review, allow: allow, replace: replace)
            busy = false
            if problem == nil { done() }
        }
    }
}
