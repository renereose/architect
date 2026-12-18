import AppKit
import Observation

/// What is chosen in Settings, kept in settings.json next to the projects: the theme, the Claude Code choice, and every
/// declared `Setting` as a flat dotted key ("terminal.fontSize": 13), written only while it differs from its default.
/// Keys the app does not know are kept. A hand edit applies without a restart. A project may set its own values in
/// `<project>/.architect/settings.json`. Observable, so a view that reads a `Theme` color or a setting is drawn again
/// when it changes. Use it from the main thread.
@Observable
final class Preferences {
    static let shared = Preferences(file: supportDir.appendingPathComponent("settings.json"))

    private struct Saved: Decodable { var theme: String?; var customThemes: [Palette]?; var connectClaude: Bool? }
    private(set) var current = Palette.architectDark
    private(set) var custom: [Palette] = []
    /// Themes of the plugins that are on, each with its plugin's title in `source`. Set by PluginManager.
    private(set) var pluginThemes: [Palette] = []
    /// Plugins' `settings.json` defaults, key to JSON value: below the owner's own values, above the declared defaults.
    /// Set by PluginManager.
    var pluginDefaults: [String: Any] = [:]
    /// Whether projects get our Claude Code hooks and MCP server. Changed through `Store.connectClaude`, which installs them.
    /// Not taken from a hand edit while running: that would leave the hooks as they are.
    var connectClaude = true { didSet { save() } }
    /// Shows the welcome wizard. Not saved.
    var welcome = false
    /// Every declared setting: the app's own, then what plugins added.
    private(set) var declarations = Setting.builtIn

    /// settings.json as read, and as it will be written: also what belongs to no declared setting, or is wrong for one.
    private var stored: [String: Any] = [:]
    /// Why settings.json is not in use, or was moved aside.
    private var unreadable: SettingProblem?
    /// Counts writes of project files, so a view that read a project's value is drawn again.
    private var projectWrites = 0
    @ObservationIgnored private var projects: [String: Overrides] = [:]
    @ObservationIgnored private let file: URL
    /// What was last read or written: an event for the app's own save finds the file unchanged.
    @ObservationIgnored private var lastData: Data?
    /// A hand edit left the file broken: the next save moves it aside instead of writing over it.
    @ObservationIgnored private var brokenOnDisk = false
    @ObservationIgnored private var watch: FileWatch?
    /// The theme settings.json names when no theme has that id yet (a plugin's, before plugins are read, or while its
    /// plugin is off). Written back unchanged until the owner picks another, and used once it shows up.
    @ObservationIgnored private var missingTheme: String?

    init(file: URL) {
        self.file = file
        if let data = try? Data(contentsOf: file) {
            if let saved = load(data) {
                _connectClaude = saved.connectClaude ?? true
            } else {
                let aside = setAside(file)  // broken, probably by a hand edit
                unreadable = SettingProblem(key: file.lastPathComponent, reason: "could not be read, so it was moved to \(aside?.lastPathComponent ?? "a .broken file") and the defaults are used")
            }
        }
        watch = FileWatch(file) { [weak self] in self?.reload() }
    }

    /// Takes in the file's contents, or nil if they are not a settings file.
    private func load(_ data: Data) -> Saved? {
        guard let all = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let saved = try? JSONDecoder().decode(Saved.self, from: data) else { return nil }
        lastData = data
        stored = all
        custom = saved.customThemes ?? []
        let themes = Palette.builtIn + custom + pluginThemes
        current = themes.first { $0.id == saved.theme } ?? .architectDark
        missingTheme = themes.contains { $0.id == saved.theme } ? nil : saved.theme
        return saved
    }

    /// Applies a hand edit of settings.json; the watch calls it. A file that is what was last read or written is left
    /// alone, so the app's own saves do not come back. A broken one leaves the last good values in use, and so does a
    /// deleted one, until the next save writes it again.
    func reload() {
        guard let data = try? Data(contentsOf: file), data != lastData else { return }
        let dark = current.dark
        if load(data) != nil {
            unreadable = nil
            brokenOnDisk = false
            if current.dark != dark { applyAppearance() }
        } else {
            lastData = data
            brokenOnDisk = true
            unreadable = SettingProblem(key: file.lastPathComponent, reason: "is not valid JSON; the last good settings stay in use until it is fixed")
        }
    }

    func isCustom(_ id: String) -> Bool { custom.contains { $0.id == id } }

    func select(_ palette: Palette) {
        current = palette
        missingTheme = nil
        applyAppearance()
        save()
    }

    /// Adds a custom theme that starts as a copy of the current one, and selects it.
    func duplicate() {
        var copy = current
        copy.id = UUID().uuidString
        copy.name += " copy"
        copy.source = nil
        custom.append(copy)
        select(copy)
    }

    /// Changes the current theme, when it is a custom one.
    func edit(_ change: (inout Palette) -> Void) {
        guard let i = custom.firstIndex(where: { $0.id == current.id }) else { return }
        change(&custom[i])
        select(custom[i])
    }

    /// Deletes the current theme, when it is a custom one.
    func deleteCurrent() {
        guard isCustom(current.id) else { return }
        custom.removeAll { $0.id == current.id }
        select(current.dark ? .architectDark : .architectLight)
    }

    /// Menus, alerts, system controls and web pages follow the app's appearance.
    func applyAppearance() {
        NSApp?.appearance = NSAppearance(named: current.dark ? .darkAqua : .aqua)
    }

    private func save() {
        if brokenOnDisk {
            let aside = setAside(file)
            unreadable = SettingProblem(key: file.lastPathComponent, reason: "was not valid JSON, so it was moved to \(aside?.lastPathComponent ?? "a .broken file")")
            brokenOnDisk = false
        }
        var all = stored
        all["theme"] = missingTheme ?? current.id
        all["customThemes"] = (try? JSONEncoder().encode(custom)).flatMap { try? JSONSerialization.jsonObject(with: $0) } ?? []
        all["connectClaude"] = connectClaude
        guard let data = Self.json(all) else { return }
        lastData = data
        try? data.write(to: file, options: .atomic)
    }

    /// Takes in the plugins' themes. The current one follows a plugin that changed it, and goes back to Architect's
    /// own when its plugin is turned off; it comes back when the plugin does, unless another was picked meanwhile.
    func setPluginThemes(_ list: [Palette]) {
        pluginThemes = list
        let old = current
        if let id = missingTheme, let p = list.first(where: { $0.id == id }) {
            current = p
            missingTheme = nil
        } else if let p = list.first(where: { $0.id == current.id }) {
            current = p
        } else if current.source != nil {
            missingTheme = current.id
            current = current.dark ? .architectDark : .architectLight
        }
        if current.dark != old.dark { applyAppearance() }
    }

    /// With JSONEncoder: JSONSerialization writes 1.1 as 1.1000000000000001, in a file people edit by hand.
    static func json(_ object: [String: Any]) -> Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try? encoder.encode(AnyJSON(value: object))
    }

    // MARK: Settings

    /// Read: `prefs[.terminalFontSize]`. Set: `prefs[.terminalFontSize] = 13`; a value the setting does not take is dropped.
    subscript<Value>(_ key: SettingKey<Value>) -> Value {
        get { key.read(value(key)) ?? key.fallback }
        set { set(key, newValue) }
    }

    /// The project's own value if it has a good one, else the owner's.
    subscript<Value>(_ key: SettingKey<Value>, project project: String?) -> Value {
        key.read(value(key, project: project)) ?? key.fallback
    }

    /// The project's own value if it has a good one, else the owner's, else the default.
    func value(_ setting: Setting, project: String? = nil) -> SettingValue {
        if let project, let v = overrides(project).values[setting.key], case .success(let ok) = setting.check(v) { return ok }
        if let v = stored[setting.key], case .success(let ok) = setting.check(v) { return ok }
        return pluginDefault(setting) ?? setting.defaultValue
    }

    /// A plugin's default for this setting, when it is a value the setting takes.
    private func pluginDefault(_ setting: Setting) -> SettingValue? {
        pluginDefaults[setting.key].flatMap { if case .success(let v) = setting.check($0) { v } else { nil } }
    }

    /// By key, for plugins and the Settings window. Nil when no setting has this key.
    func value(_ key: String, project: String? = nil) -> SettingValue? {
        setting(key).map { value($0, project: project) }
    }

    /// Whether the owner, or with a project the project itself, set this one.
    func isSet(_ key: String, project: String? = nil) -> Bool {
        project.map { overrides($0).values[key] != nil } ?? (stored[key] != nil)
    }

    /// Sets the owner's value, or with a project that project's own. Nil goes back to the default, or for a project to
    /// the owner's value. Returns why not: no such setting, a value it does not take, or a project file that is not
    /// valid JSON (never written over).
    @discardableResult
    func set(_ key: String, _ value: SettingValue?, project: String? = nil) -> String? {
        guard let setting = setting(key) else { return "There is no setting \(key)." }
        var checked: SettingValue?
        if let value {
            switch setting.check(value.json) {
            case .success(let v): checked = v
            case .failure(let p): return "\(key) \(p.reason)."
            }
        }
        if let project { return override(key, checked?.json, project: project) }
        stored[key] = checked == (pluginDefault(setting) ?? setting.defaultValue) ? nil : checked?.json
        save()
        return nil
    }

    @discardableResult
    func set<Value>(_ key: SettingKey<Value>, _ value: Value?, project: String? = nil) -> String? {
        set(key.key, value.map(key.wrap), project: project)
    }

    func setting(_ key: String) -> Setting? { declarations.first { $0.key == key } }

    /// Section names in the order of their first setting.
    var sections: [String] {
        declarations.reduce(into: []) { if !$0.contains($1.section) { $0.append($1.section) } }
    }

    func declarations(in section: String) -> [Setting] { declarations.filter { $0.section == section } }

    /// Adds a setting at run time, for a plugin. A value for it already in settings.json applies at once.
    /// Returns why not: the key is taken, or the default is not a value the setting takes.
    @discardableResult
    func declare(_ new: Setting) -> String? {
        guard !new.key.isEmpty, setting(new.key) == nil, !["theme", "customThemes", "connectClaude"].contains(new.key) else { return "\(new.key) is taken." }
        if case .failure(let p) = new.check(new.defaultValue.json) { return "The default of \(new.key) \(p.reason)." }
        declarations.append(new)
        return nil
    }

    /// Removes what `declare` added under `prefix` (a plugin's name and a dot), when that plugin is turned off.
    /// The app's own settings stay, and so do the owner's values in settings.json.
    func undeclare(prefix: String) {
        declarations.removeAll { $0.key.hasPrefix(prefix) && !Setting.builtIn.contains($0) }
    }

    /// What could not be used from settings.json, for the Settings window. Each such setting has its default.
    var problems: [SettingProblem] { (unreadable.map { [$0] } ?? []) + problems(in: stored) }

    /// The same for a project's own file.
    func problems(project: String) -> [SettingProblem] {
        let o = overrides(project)
        return o.broken ? [SettingProblem(key: ".architect/settings.json", reason: "is not valid JSON; the project uses your settings until it is fixed")] : problems(in: o.values)
    }

    private func problems(in values: [String: Any]) -> [SettingProblem] {
        declarations.compactMap { s in values[s.key].flatMap { if case .failure(let p) = s.check($0) { p } else { nil } } }
    }

    // MARK: Project overrides

    private struct Overrides {
        var date: Date?, size: Int?
        var values: [String: Any] = [:]
        var broken = false
    }

    static func overridesFile(_ project: String) -> URL {
        URL(fileURLWithPath: project, isDirectory: true).appendingPathComponent(".architect/settings.json")
    }

    /// The project's file, read again when its date or size changed.
    private func overrides(_ project: String) -> Overrides {
        _ = projectWrites
        let path = Self.overridesFile(project).path
        let attributes = try? FileManager.default.attributesOfItem(atPath: path)
        let date = attributes?[.modificationDate] as? Date, size = attributes?[.size] as? Int
        if let o = projects[project], o.date == date, o.size == size { return o }
        var o = Overrides(date: date, size: size)
        if let data = FileManager.default.contents(atPath: path) {
            if let all = try? JSONSerialization.jsonObject(with: data) as? [String: Any] { o.values = all } else { o.broken = true }
        }
        projects[project] = o
        return o
    }

    /// Writes one key of a project's file, keeping the rest; the file goes when nothing is left in it.
    private func override(_ key: String, _ json: Any?, project: String) -> String? {
        var o = overrides(project)
        let url = Self.overridesFile(project)
        guard !o.broken else { return "\(url.path) is not valid JSON." }
        o.values[key] = json
        do {
            if o.values.isEmpty {
                if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
            } else {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                guard let data = Self.json(o.values) else { return "\(url.path) could not be written." }
                try data.write(to: url, options: .atomic)
            }
        } catch {
            return error.localizedDescription
        }
        projects[project] = nil
        projectWrites += 1
        return nil
    }
}

/// Parsed JSON, or values from `SettingValue.json`, for JSONEncoder.
private struct AnyJSON: Encodable {
    let value: Any

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch value {
        case let n as NSNumber where CFGetTypeID(n) == CFBooleanGetTypeID(): try c.encode(n.boolValue)
        case let n as NSNumber: try CFNumberIsFloatType(n) ? c.encode(n.doubleValue) : c.encode(n.int64Value)
        case let s as String: try c.encode(s)
        case let a as [Any]: try c.encode(a.map(AnyJSON.init))
        case let d as [String: Any]: try c.encode(d.mapValues(AnyJSON.init))
        case is NSNull: try c.encodeNil()
        default: throw EncodingError.invalidValue(value, .init(codingPath: c.codingPath, debugDescription: "not JSON"))
        }
    }
}
