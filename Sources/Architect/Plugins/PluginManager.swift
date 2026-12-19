import AppKit
import Combine
import Observation
import SwiftUI

/// What the owner decided about one plugin. Kept in `<data folder>/plugins.json` by the plugin's folder path, never in
/// the plugin or the project, so a cloned repository cannot say it is trusted.
struct PluginState: Codable, Equatable {
    /// Turned off by the owner. A user plugin is on unless this says otherwise.
    var off: Bool?
    /// A project's plugin is used only once the owner trusts it for that project.
    var trusted: Bool?
    /// Permissions granted, of those in `PluginManifest.known`.
    var granted: [String]?
    /// The exact shell lines the owner saw and allowed. A command whose line changed since waits to be allowed again.
    var approved: [String]?
    /// Lines a panel asked to run that the owner told it to run from then on without asking. Dropped on an update.
    var lines: [String]?
}

/// What is to be agreed to before a plugin is installed, updated, added from a folder, trusted, or allowed commands.
struct PluginReview: Identifiable {
    enum Kind { case install(clone: URL), link(URL), update(commit: String), trust, allow, permissions }
    let id = UUID()
    let kind: Kind
    /// As it would be: the clone, the folder, the fetched version (its manifest and commands only), or the plugin itself.
    let plugin: Plugin
    /// For install and link, an installed plugin of the same name; for update, the plugin as it is now.
    let existing: Plugin?
}

/// Finds plugins (`<data folder>/plugins/<name>/` and each project's `.architect/plugins/<name>/`), keeps what the owner
/// decided about each, and puts what the ones that are on contribute into the app: themes into Preferences, commands
/// into the CommandRegistry, icons into FileIcon, languages and snippets into the editor, settings and shortcuts.
/// Reading a plugin never runs anything; only an allowed command does, when the owner picks it.
@MainActor @Observable
final class PluginManager {
    static let shared = PluginManager(home: supportDir, prefs: .shared, registry: .shared)
    /// Posted after each change to what plugins contribute; the editor sends their languages and snippets again.
    static let changed = Notification.Name("ArchitectPluginsChanged")

    /// The owner's plugins: `<data folder>/plugins/`.
    let folder: URL
    /// Every plugin found, loaded or not: the owner's by name, then each project's.
    private(set) var plugins: [Plugin] = []
    private(set) var state: [String: PluginState] = [:]
    /// What applying a plugin turned up (a setting it could not declare, a default that does not fit), by plugin id.
    private(set) var notes: [String: [String]] = [:]
    /// What the plugins that are on add, merged; the first plugin wins a clash.
    private(set) var icons: [String: FileIcon.Look] = [:]
    private(set) var keys: [String: String] = [:]
    /// For the editor: per plugin, its name, languages and snippets.
    @ObservationIgnored private(set) var editorData: [[String: Any]] = []
    /// The projects whose `.architect/plugins` are read.
    var projects: [Project] = []

    @ObservationIgnored private let stateFile: URL
    @ObservationIgnored private let prefs: Preferences
    @ObservationIgnored private let registry: CommandRegistry
    @ObservationIgnored private weak var store: Store?
    @ObservationIgnored private weak var terminals: Terminals?
    @ObservationIgnored private var sources: Set<String> = []
    @ObservationIgnored private var declared: Set<String> = []
    @ObservationIgnored private var watching: AnyCancellable?

    init(home: URL, prefs: Preferences, registry: CommandRegistry) {
        folder = home.appendingPathComponent("plugins", isDirectory: true)
        stateFile = home.appendingPathComponent("plugins.json")
        self.prefs = prefs
        self.registry = registry
        if let data = try? Data(contentsOf: stateFile) {
            // Unreadable: kept aside, and every plugin starts untrusted and without grants, which is the safe side.
            if let s = try? JSONDecoder().decode([String: PluginState].self, from: data) { state = s } else { setAside(stateFile) }
        }
    }

    /// Reads the plugins and follows the projects. Called once, by the main window.
    func start(store: Store, terminals: Terminals) {
        guard self.store == nil else { return }
        self.store = store
        self.terminals = terminals
        projects = store.projects
        try? FileManager.default.removeItem(at: folder.appendingPathComponent(".incoming"))  // clones never reviewed
        watching = store.$projects.removeDuplicates { $0.map(\.path) == $1.map(\.path) }.dropFirst().sink { [weak self] list in
            MainActor.assumeIsolated { self?.projects = list; self?.reload() }
        }
        registry.register(Command(id: "plugins.reload", title: { "Reload Plugins" }, run: { [weak self] in self?.reload() }))
        registry.register(Command(id: "plugins.export", title: { "Export My Setup as a Plugin…" }, run: { [weak self] in self?.exportWithPanel() }))
        reload()
        followKeys()
    }

    /// Settings that choose a program to run. A plugin's default for one is never used: it would run in every new
    /// terminal without terminal:run. Add any new setting of that kind here.
    static let refusedDefaults: Set<String> = [Setting.terminalShell.key, Setting.terminalShellArgs.key, Setting.terminalEnv.key]

    static func projectFolder(_ project: String) -> URL {
        URL(fileURLWithPath: project, isDirectory: true).appendingPathComponent(".architect/plugins", isDirectory: true)
    }

    /// Reads every plugin folder again and applies the ones that are on.
    func reload() {
        let fm = FileManager.default
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        func scan(_ dir: URL, _ scope: Plugin.Scope) -> [Plugin] {
            ((try? fm.contentsOfDirectory(atPath: dir.path)) ?? []).filter { !$0.hasPrefix(".") }.sorted().compactMap { name in
                let url = dir.appendingPathComponent(name, isDirectory: true)
                var isDir: ObjCBool = false
                // A link that points nowhere is listed too, as broken, so it can be removed.
                return !fm.fileExists(atPath: url.path, isDirectory: &isDir) || isDir.boolValue ? Plugin.load(url, scope: scope) : nil
            }
        }
        plugins = scan(folder, .user) + projects.flatMap { scan(Self.projectFolder($0.path), .project($0.id)) }
        apply()
    }

    /// Loaded, and on: an owner's plugin unless turned off, a project's once trusted and not turned off.
    func isOn(_ p: Plugin) -> Bool {
        guard p.manifest != nil else { return false }
        let s = state[p.id] ?? PluginState()
        if case .project = p.scope, s.trusted != true { return false }
        return s.off != true
    }

    /// The commands that may run: the plugin asks for terminal:run, the owner granted it, and allowed this exact line.
    func allowed(_ p: Plugin) -> [PluginCommand] {
        let s = state[p.id] ?? PluginState()
        guard asksToRun(p), s.granted?.contains("terminal:run") == true else { return [] }
        return p.commands.filter { s.approved?.contains($0.run) == true }
    }

    func asksToRun(_ p: Plugin) -> Bool { p.manifest?.permissions.contains("terminal:run") == true }

    /// What a plugin that is on may do now: what the owner granted, of what it still asks for and the app knows.
    func granted(_ id: String) -> Set<String> {
        guard let p = plugins.first(where: { $0.id == id }), isOn(p) else { return [] }
        return Set(state[id]?.granted ?? []).intersection(p.manifest?.permissions ?? []).intersection(PluginManifest.known)
    }

    /// Whether a panel may run `line` without asking: the owner allowed that exact line, as a command or from a panel.
    func lineAllowed(_ id: String, _ line: String) -> Bool {
        granted(id).contains("terminal:run") && (state[id]?.approved?.contains(line) == true || state[id]?.lines?.contains(line) == true)
    }

    func allowLine(_ id: String, _ line: String) {
        guard !lineAllowed(id, line) else { return }
        state[id, default: PluginState()].lines = (state[id]?.lines ?? []) + [line]
        save()
    }

    /// Puts what the plugins that are on contribute into the app, and takes out what the others had put in.
    func apply() {
        var used = Set<String>(), active: [Plugin] = [], notes: [String: [String]] = [:]
        for p in plugins where isOn(p) {
            if used.insert(p.name).inserted { active.append(p) } else { notes[p.id, default: []].append("Another plugin named \(p.name) is on, so this one is left out.") }
        }
        for name in declared { prefs.undeclare(prefix: name + ".") }
        declared = []
        var themes: [Palette] = [], icons: [String: FileIcon.Look] = [:], defaults: [String: Any] = [:], keys: [String: String] = [:]
        var editor: [[String: Any]] = [], sources: Set<String> = []
        for p in active {
            themes += p.themes
            icons.merge(p.icons) { a, _ in a }
            defaults.merge(p.defaults.filter { !Self.refusedDefaults.contains($0.key) }) { a, _ in a }
            keys.merge(p.keys) { a, _ in a }
            if !p.languages.isEmpty || !p.snippets.isEmpty { editor.append(["name": p.name, "languages": p.languages, "snippets": p.snippets]) }
            for s in p.declarations { if let why = prefs.declare(s) { notes[p.id, default: []].append("settings.json: \(why)") } }
            declared.insert(p.name)
            // A command may not take the id of one it did not register (a plugin named "file" with a command "save"
            // would otherwise become Save, and its shortcut).
            let source = "plugin:" + p.name
            let own = commands(of: p).filter { c in
                guard let other = registry.command(c.id), other.source != source else { return true }
                notes[p.id, default: []].append("\(c.id) is taken by another command, so this one is left out.")
                return false
            }
            registry.replace(source: source, with: own)
            mount(p, source: source)
            sources.insert(source)
        }
        for s in self.sources.subtracting(sources) { registry.replace(source: s, with: []); mount(nil, source: s) }
        self.sources = sources
        for p in active {  // once every plugin's settings are declared
            for (key, value) in p.defaults.sorted(by: { $0.key < $1.key }) {
                if Self.refusedDefaults.contains(key) { notes[p.id, default: []].append("settings.json: \(key) chooses a program to run, so a plugin cannot set it."); continue }
                guard let s = prefs.setting(key) else { notes[p.id, default: []].append("settings.json: there is no setting \(key)."); continue }
                if case .failure(let e) = s.check(value) { notes[p.id, default: []].append("settings.json: \(key) \(e.reason).") }
            }
        }
        prefs.pluginDefaults = defaults
        prefs.setPluginThemes(themes)
        self.icons = icons
        self.keys = keys
        self.notes = notes
        editorData = editor
        applyKeys()
        NotificationCenter.default.post(name: Self.changed, object: self)
    }

    private func commands(of p: Plugin) -> [Command] {
        let prefs = prefs
        return allowed(p).map { c in
            Command(id: "\(p.name).\(c.id)", title: { c.title }, group: p.title, shortcut: c.keys.flatMap { Shortcut($0) },
                    enabled: { [weak self] in self?.project(for: p) != nil }, run: { [weak self] in self?.run(c, of: p) })
        } + p.themes.map { t in
            Command(id: "theme.\(t.id)", title: { "Theme: \(t.name)" }, run: { prefs.select(t) })
        }
    }

    /// Puts a plugin's panels where they go (tabs, Overview cards, terminal panes' buttons), or takes them out.
    private func mount(_ p: Plugin?, source: String) {
        var only: UUID?
        if case .project(let id)? = p?.scope { only = id }
        let panels = (p?.panels ?? []).map { MountedPanel(plugin: p!.id, name: p!.name, title: p!.title, folder: p!.folder, panel: $0, project: only) }
        TabEntry.registry.replace(source: source, with: panels.filter { $0.panel.place == .tab }.map { m in
            TabEntry(tab: m.tab, title: m.panel.title, icon: m.panel.icon, project: m.project) { project, _ in
                AnyView(PluginPanelView(panel: m, project: project.wrappedValue.id))
            }
        })
        OverviewCardEntry.registry.replace(source: source, with: panels.filter { $0.panel.place == .overview }.map { m in
            OverviewCardEntry(id: m.id, column: 1, project: m.project) { overview in
                AnyView(OverviewCard(title: m.panel.title, count: 0) {
                    PluginPanelView(panel: m, project: overview.project.id).frame(height: m.panel.height)
                })
            }
        })
        MountedPanel.paneButtons.replace(source: source, with: panels.filter { $0.panel.place == .terminal })
    }

    /// The shortcuts in use: the owner's `keys` setting over the plugins' keys.json.
    func applyKeys() {
        let merged = keys.merging(prefs[.keys]) { $1 }
        if merged != registry.overrides { registry.setOverrides(merged) }
    }

    private func followKeys() {
        withObservationTracking { _ = prefs[.keys] } onChange: { [weak self] in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.applyKeys(); self?.followKeys() } }
        }
    }

    // MARK: Running a command

    /// Where a command runs: a project's plugin in its own project; the owner's in the project open in the window.
    func project(for p: Plugin) -> Project? {
        let all = store?.projects ?? projects
        if case .project(let id) = p.scope { return all.first { $0.id == id } }
        return all.first { $0.id.uuidString == UserDefaults.standard.string(forKey: "selectedProject") }
    }

    /// Runs an allowed command: typed into a new terminal (in the focused pane's place, or split to its right), or
    /// with /bin/zsh -lc in the project's folder with its output in a sheet. The line is the one the owner allowed,
    /// as read then; it is not read from disk again.
    func run(_ c: PluginCommand, of p: Plugin) {
        guard let project = project(for: p), allowed(p).contains(c) else { return }
        switch c.place {
        case .background:
            PluginRun.start(c, in: project.activePath)
        case .terminal, .split:
            if let terminals { Self.runInTerminal(c.run, in: project, terminals: terminals, split: c.place == .split) }
        }
    }

    /// Types `line` into a new terminal of the project and shows it.
    static func runInTerminal(_ line: String, in project: Project, terminals: Terminals, split: Bool = false) {
        let id = UUID().uuidString
        terminals.view(for: id, project: project.id, root: project.path, cwd: project.activePath, attachNow: true).send(txt: line + "\n")
        UserDefaults.standard.set(project.id.uuidString, forKey: "selectedProject")
        UserDefaults.standard.set(ProjectTab.sessions.rawValue, forKey: "tab")
        terminals.show(id, in: project.id, split: split ? .right : .here)
    }

    // MARK: What the owner decides

    func setOn(_ p: Plugin, _ on: Bool) { change(p.id) { $0.off = on ? nil : true } }

    /// Takes back terminal:run: its commands go at once, and its panels ask again for every line.
    func disallowCommands(_ p: Plugin) {
        change(p.id) { $0.granted = $0.granted?.filter { $0 != "terminal:run" }; $0.approved = nil; $0.lines = nil }
    }

    private func change(_ id: String, _ edit: (inout PluginState) -> Void) {
        edit(&state[id, default: PluginState()])
        save()
        apply()
    }

    private func save() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try? encoder.encode(state).write(to: stateFile, options: .atomic)
    }

    /// Clones `url` into a hidden folder and reads it, for the owner to look at before anything is installed. With
    /// `path` (from the public index), the plugin is that folder of the repository, and is installed without its Git
    /// history, so it cannot be updated in place.
    func prepareInstall(_ url: String, path: String? = nil) async -> Result<PluginReview, PluginError> {
        if let why = PluginInstaller.check(url: url) { return .failure(PluginError(why)) }
        if let path, !PluginIndex.validPath(path) { return .failure(PluginError("\"\(path)\" is not a usable folder in a repository.")) }
        let top = PluginInstaller.incoming(in: folder), u = url.trimmingCharacters(in: .whitespaces)
        let cloned: Result<Plugin, PluginError> = await Task.detached {
            if let why = PluginInstaller.clone(u, to: top) { return .failure(PluginError(why)) }
            guard let dir = path == nil ? top : PluginInstaller.subfolder(top, path!) else {
                return .failure(PluginError("The repository has no folder \(path!), or it leads out of the repository."))
            }
            return .success(Plugin.load(dir, scope: .user))
        }.value
        switch cloned {
        case .failure(let e):
            try? FileManager.default.removeItem(at: top)
            return .failure(e)
        case .success(let p):
            guard p.manifest != nil else {
                try? FileManager.default.removeItem(at: top)
                return .failure(PluginError(p.problems.first ?? "It is not a plugin."))
            }
            return .success(PluginReview(kind: .install(clone: p.folder), plugin: p, existing: installed(p.name)))
        }
    }

    /// Reads a folder to add as a link, for working on a plugin.
    func prepareLink(_ dir: URL) -> Result<PluginReview, PluginError> {
        let p = Plugin.load(dir, scope: .user)
        guard p.manifest != nil else { return .failure(PluginError(p.problems.first ?? "It is not a plugin.")) }
        return .success(PluginReview(kind: .link(dir), plugin: p, existing: installed(p.name)))
    }

    /// Fetches the newest version, for the owner to look at before switching. Nil when it is up to date.
    func prepareUpdate(_ p: Plugin) async -> Result<PluginReview?, PluginError> {
        guard p.git else { return .failure(PluginError("Only a plugin installed from a Git URL can be updated.")) }
        let dir = p.folder
        switch await Task.detached(operation: { PluginInstaller.fetch(dir) }).value {
        case .failure(let e): return .failure(e)
        case .success(nil): return .success(nil)
        case .success(let f?):
            let new = Plugin(folder: p.folder, scope: p.scope, git: true, manifest: f.manifest, commands: f.commands, keys: f.keys)
            return .success(PluginReview(kind: .update(commit: f.commit), plugin: new, existing: p))
        }
    }

    func installed(_ name: String) -> Plugin? {
        plugins.first { $0.scope == .user && ($0.name == name || $0.folder.lastPathComponent == name) }
    }

    /// Does what the review was for. `allow` grants terminal:run for exactly the command lines shown; off, it is taken
    /// back, so a permission or line that is new is never granted without being shown. `grant` is the other
    /// permissions ticked in the review; nil keeps what was granted before.
    func confirm(_ r: PluginReview, allow: Bool, replace: Bool, grant: Set<String>? = nil) async -> String? {
        let name = r.plugin.name, root = folder
        var id = r.plugin.id, fresh = false
        switch r.kind {
        case .install(let clone):
            if let why = await Task.detached(operation: { PluginInstaller.place(clone, name: name, in: root, replace: replace) }).value { return why }
            id = folder.appendingPathComponent(name, isDirectory: true).path
            fresh = true
        case .link(let dir):
            if let why = PluginInstaller.link(dir, name: name, in: root, replace: replace) { return why }
            id = folder.appendingPathComponent(name, isDirectory: true).path
            fresh = true
        case .update(let commit):
            let dir = r.plugin.folder
            if let why = await Task.detached(operation: { PluginInstaller.switchTo(commit, in: dir) }).value { return why }
        case .trust, .allow, .permissions:
            break
        }
        var s = fresh ? PluginState() : state[id] ?? PluginState()
        if case .trust = r.kind { s.trusted = true; s.off = nil }
        // What it had stays, as far as it still asks for it; a permission it did not have only when ticked here.
        let asked = Set(r.plugin.manifest?.permissions ?? []).intersection(PluginManifest.known)
        var granted = (grant ?? Set(s.granted ?? [])).intersection(asked).subtracting(["terminal:run"])
        let run = allow && asksToRun(r.plugin)
        if run { granted.insert("terminal:run") }
        var updated = false
        if case .update = r.kind { updated = true }
        s.granted = granted.isEmpty ? nil : granted.sorted()
        s.approved = run ? r.plugin.commands.map(\.run) : nil
        s.lines = run && !updated ? s.lines : nil
        state[id] = s
        save()
        reload()
        cancel(r)  // what is left of a clone that held the plugin in one of its folders
        return nil
    }

    /// Drops a clone that was not installed, or what is left of one.
    func cancel(_ r: PluginReview) {
        if case .install(let clone) = r.kind, let top = PluginInstaller.incomingTop(of: clone, in: folder) {
            try? FileManager.default.removeItem(at: top)
        }
    }

    /// Moves an owner's plugin to the Trash, or unlinks a linked folder. A project's plugins belong to the project.
    @discardableResult
    func remove(_ p: Plugin, discard: (URL) throws -> Void = PluginInstaller.trash) -> String? {
        guard p.scope == .user else { return "A project's plugins are part of the project. Turn it off instead." }
        if let why = PluginInstaller.remove(p.folder, in: folder, discard: discard) { return why }
        state[p.id] = nil
        save()
        reload()
        return nil
    }

    // MARK: Export

    func exportWithPanel() {
        let panel = NSSavePanel()
        panel.title = "Export My Setup as a Plugin"
        panel.message = "A new plugin folder with your own themes, shortcuts and changed settings. Its name is the plugin's: lowercase letters, digits and dashes."
        panel.nameFieldStringValue = "my-setup"
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if let why = PluginInstaller.export(to: url, prefs: prefs) { Self.tell("Could not export your setup", why) } else { NSWorkspace.shared.activateFileViewerSelecting([url]) }
    }

    static func tell(_ title: String, _ text: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        alert.runModal()
    }
}
