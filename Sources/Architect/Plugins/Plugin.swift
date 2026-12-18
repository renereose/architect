import AppKit

/// Why a plugin, or one of its files, could not be used. Said in plain words: the plugin list shows it as it is.
struct PluginError: Error, CustomStringConvertible {
    let description: String
    init(_ text: String) { description = text }
}

/// plugin.json. Only `name` is required. Keys the app does not know are kept in `extra` and otherwise ignored, so a
/// later version can add some without breaking older plugins. `panels` is read from `extra` by `Plugin.load`, so a
/// panel that cannot be used costs that list, not the plugin.
struct PluginManifest {
    var name: String
    var title: String
    var version = "", description = "", author = "", homepage = "", minAppVersion = ""
    /// What it asks to be allowed. The app knows only `known`; others are listed and never granted.
    var permissions: [String] = []
    var extra: [String: Any] = [:]

    static let known = ["tasks:read", "tasks:write", "files:read", "terminal:run", "network"]

    /// Lowercase letters, digits and dashes: the name is the plugin's id, its folder's name and its commands' prefix.
    static func validName(_ s: String) -> Bool { s.range(of: "^[a-z0-9][a-z0-9-]{0,63}$", options: .regularExpression) != nil }

    init(name: String, title: String? = nil) { self.name = name; self.title = title ?? name }

    static func parse(_ data: Data) throws -> PluginManifest {
        guard var all = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { throw PluginError("plugin.json is not a JSON object.") }
        guard let name = all.removeValue(forKey: "name") as? String else { throw PluginError("plugin.json has no \"name\".") }
        guard validName(name) else { throw PluginError("\"\(name)\" is not a usable name: use lowercase letters, digits and dashes, starting with a letter or digit.") }
        var m = PluginManifest(name: name)
        func text(_ key: String) throws -> String? {
            guard let v = all.removeValue(forKey: key) else { return nil }
            guard let s = v as? String else { throw PluginError("\"\(key)\" in plugin.json must be text.") }
            return s
        }
        m.title = try text("title").flatMap { $0.isEmpty ? nil : $0 } ?? name
        m.version = try text("version") ?? ""
        m.description = try text("description") ?? ""
        m.author = try text("author") ?? ""
        m.homepage = try text("homepage") ?? ""
        m.minAppVersion = try text("minAppVersion") ?? ""
        if let p = all.removeValue(forKey: "permissions") {
            guard let list = p as? [String] else { throw PluginError("\"permissions\" in plugin.json must be a list of text.") }
            m.permissions = list
        }
        m.extra = all
        return m
    }

    /// Whether `version` ("1.2.3") is at least `minimum`. Missing parts count as 0; anything that is not a number, too.
    static func atLeast(_ version: String, _ minimum: String) -> Bool {
        let a = version.split(separator: ".").map { Int($0) ?? 0 }, b = minimum.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(a.count, b.count) where (i < a.count ? a[i] : 0) != (i < b.count ? b[i] : 0) {
            return (i < a.count ? a[i] : 0) > (i < b.count ? b[i] : 0)
        }
        return true
    }
}

/// One line of commands.json: a shell line the owner approved, run in a project.
struct PluginCommand: Equatable {
    enum Place: String { case terminal, split, background }
    let id: String
    let title: String
    let run: String
    let place: Place
    let keys: String?
}

/// A plugin folder as read from disk: its manifest and everything it contributes, found by file name. Reading never
/// runs anything. A file that cannot be used is left out with a line in `problems`; a broken manifest leaves the whole
/// plugin out.
struct Plugin: Identifiable {
    enum Scope: Hashable { case user, project(UUID) }

    /// Where it was found; for a linked one, the link.
    let folder: URL
    let scope: Scope
    /// A link to a folder elsewhere, added with "Add Local Folder…".
    var linked = false
    /// An owner's plugin installed from a Git URL, so it can be updated. Never a project's: its .git would be the
    /// repository's own, and git reads its config.
    var git = false
    var manifest: PluginManifest?
    var problems: [String] = []
    var themes: [Palette] = []
    var commands: [PluginCommand] = []
    /// File name or extension, lowercased, to its icon.
    var icons: [String: FileIcon.Look] = [:]
    /// For the editor, as Monaco takes them: id, extensions, filenames, aliases, configuration, monarch.
    var languages: [[String: Any]] = []
    /// Language id to snippets: name, prefix, body, description.
    var snippets: [String: [[String: String]]] = [:]
    var defaults: [String: Any] = [:]
    var declarations: [Setting] = []
    var keys: [String: String] = [:]
    var panels: [PluginPanel] = []

    var id: String { folder.path }
    var name: String { manifest?.name ?? folder.lastPathComponent }
    var title: String { manifest?.title ?? folder.lastPathComponent }

    /// What it adds, for the list: "1 theme · 2 commands".
    var counts: String {
        func n(_ count: Int, _ word: String) -> String? { count == 0 ? nil : "\(count) \(word)\(count == 1 ? "" : "s")" }
        let all = [n(themes.count, "theme"), n(commands.count, "command"), n(icons.count, "icon"), n(languages.count, "language"),
                   n(snippets.values.map(\.count).reduce(0, +), "snippet"), n(declarations.count + defaults.count, "setting"), n(keys.count, "shortcut"),
                   n(panels.count, "panel")]
        let text = all.compactMap { $0 }.joined(separator: " · ")
        return text.isEmpty ? "Adds nothing" : text
    }

    /// The version of the running app, or nil under `swift run`, where `minAppVersion` is not checked.
    static let appVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String

    static func load(_ folder: URL, scope: Scope, appVersion: String? = Plugin.appVersion) -> Plugin {
        var p = Plugin(folder: folder, scope: scope)
        let fm = FileManager.default
        p.linked = (try? fm.destinationOfSymbolicLink(atPath: folder.path)) != nil
        let root = folder.resolvingSymlinksInPath()
        p.git = scope == .user && !p.linked && fm.fileExists(atPath: root.appendingPathComponent(".git").path)
        func note(_ text: String) { p.problems.append(text) }
        // A file is read only if it is inside the plugin once links are followed: a cloned plugin cannot point at
        // the owner's other files.
        func read(_ rel: String) -> Data? {
            let url = root.appendingPathComponent(rel).resolvingSymlinksInPath()
            guard url.path.hasPrefix(root.path + "/") else { note("\(rel) points outside the plugin, so it is left out."); return nil }
            return fm.contents(atPath: url.path)
        }
        func json(_ rel: String) -> Any? {
            guard let data = read(rel) else { return nil }
            guard let v = try? JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed) else { note("\(rel) is not valid JSON."); return nil }
            return v
        }
        func files(_ dir: String) -> [String] {
            ((try? fm.contentsOfDirectory(atPath: root.appendingPathComponent(dir).path)) ?? [])
                .filter { $0.hasSuffix(".json") && !$0.hasPrefix(".") }.sorted().map { dir + "/" + $0 }
        }

        guard let data = read("plugin.json") else { p.problems = ["There is no plugin.json in this folder."]; return p }
        do { p.manifest = try PluginManifest.parse(data) } catch { p.problems = ["\(error)"]; return p }
        let m = p.manifest!
        if !m.minAppVersion.isEmpty, let appVersion, !PluginManifest.atLeast(appVersion, m.minAppVersion) {
            p.problems = ["It needs Architect \(m.minAppVersion) or later; this is \(appVersion)."]
            p.manifest = nil
            return p
        }
        for unknown in m.permissions where !PluginManifest.known.contains(unknown) {
            note("It asks for \"\(unknown)\", which this version of Architect does not know; that is never granted.")
        }

        for f in files("themes") {
            guard let d = read(f) else { continue }
            do {
                var t = try JSONDecoder().decode(Palette.self, from: d)
                t.id = m.name + "." + t.id
                t.source = m.title
                p.themes.append(t)
            } catch { note("\(f) is not a theme: it needs \"id\", \"name\", \"dark\" and \"colors\".") }
        }
        if let v = json("commands.json") {
            do { p.commands = try parseCommands(v) } catch { note("commands.json: \(error)") }
        }
        if let v = json("icons.json") {
            do { p.icons = try parseIcons(v) } catch { note("icons.json: \(error)") }
        }
        for f in files("languages") {
            guard let v = json(f) else { continue }
            do { p.languages.append(try parseLanguage(v)) } catch { note("\(f): \(error)") }
        }
        for f in files("snippets") {
            guard let v = json(f) else { continue }
            let language = String((f as NSString).lastPathComponent.dropLast(5))
            do { p.snippets[language] = try parseSnippets(v) } catch { note("\(f): \(error)") }
        }
        if let v = json("settings.json") {
            do { (p.defaults, p.declarations) = try parseSettings(v, plugin: m.name) } catch { note("settings.json: \(error)") }
        }
        if let v = json("keys.json") {
            do { p.keys = try parseKeys(v) } catch { note("keys.json: \(error)") }
        }
        if let v = m.extra["panels"] {
            do {
                p.panels = try parsePanels(v).filter { panel in
                    guard read(panel.page) != nil else { note("panels: \(panel.page) is missing, so \(panel.id) is left out."); return false }
                    return true
                }
            } catch { note("panels in plugin.json: \(error)") }
        }
        return p
    }

    // MARK: The files, one parser each. Each throws for the whole file or skips a bad entry, so a typo costs one line.

    static func parseCommands(_ v: Any) throws -> [PluginCommand] {
        guard let list = v as? [[String: Any]] else { throw PluginError("must be a list of objects.") }
        var out: [PluginCommand] = []
        for (i, c) in list.enumerated() {
            let id = c["id"] as? String ?? ""
            guard id.range(of: "^[A-Za-z0-9_.-]+$", options: .regularExpression) != nil else { throw PluginError("command \(i + 1) needs an \"id\" of letters, digits, dots, dashes or underscores.") }
            guard let run = c["run"] as? String, !run.trimmingCharacters(in: .whitespaces).isEmpty, !run.contains(where: \.isNewline) else { throw PluginError("\(id) needs \"run\": one line of shell.") }
            guard let place = PluginCommand.Place(rawValue: c["where"] as? String ?? "terminal") else { throw PluginError("\(id): \"where\" must be \"terminal\", \"split\" or \"background\".") }
            let keys = c["keys"] as? String
            if let keys, Shortcut(keys) == nil { throw PluginError("\(id): \"\(keys)\" is not a shortcut, like \"ctrl+alt+t\".") }
            guard !out.contains(where: { $0.id == id }) else { throw PluginError("two commands are called \(id).") }
            out.append(PluginCommand(id: id, title: c["title"] as? String ?? id, run: run, place: place, keys: keys))
        }
        return out
    }

    static func parseIcons(_ v: Any) throws -> [String: FileIcon.Look] {
        guard let map = v as? [String: [String: String]] else { throw PluginError("must map names to {\"symbol\", \"color\"}.") }
        var out: [String: FileIcon.Look] = [:]
        for (key, look) in map {
            guard let symbol = look["symbol"], NSImage(systemSymbolName: symbol, accessibilityDescription: nil) != nil else {
                throw PluginError("\(key): \"\(look["symbol"] ?? "")\" is not an SF Symbol.")
            }
            let color = look["color"] ?? "secondary"
            guard Palette.Slot(rawValue: color) != nil || FileIcon.Look.hex(color) != nil else { throw PluginError("\(key): \"\(color)\" is not a palette colour or #RRGGBB.") }
            out[key.lowercased()] = FileIcon.Look(symbol, color)
        }
        return out
    }

    static func parseLanguage(_ v: Any) throws -> [String: Any] {
        guard let d = v as? [String: Any], let id = d["id"] as? String, id.range(of: "^[A-Za-z0-9_.+-]+$", options: .regularExpression) != nil else {
            throw PluginError("needs an \"id\" of letters, digits and . + - _.")
        }
        var out: [String: Any] = ["id": id]
        for key in ["extensions", "filenames", "aliases"] {
            guard let list = d[key] else { continue }
            guard let strings = list as? [String] else { throw PluginError("\"\(key)\" must be a list of text.") }
            out[key] = strings
        }
        if let c = d["configuration"] {
            guard c is [String: Any] else { throw PluginError("\"configuration\" must be an object.") }
            out["configuration"] = c
        }
        if let t = d["monarch"] {
            guard let t = t as? [String: Any], t["tokenizer"] is [String: Any] else { throw PluginError("\"monarch\" must be an object with a \"tokenizer\".") }
            out["monarch"] = t
        }
        return out
    }

    /// The VS Code snippet shape: name to {prefix, body, description}; prefix and body may be text or a list of it.
    static func parseSnippets(_ v: Any) throws -> [[String: String]] {
        guard let map = v as? [String: [String: Any]] else { throw PluginError("must map names to {\"prefix\", \"body\"}.") }
        func lines(_ x: Any?) -> [String]? { (x as? String).map { [$0] } ?? x as? [String] }
        var out: [[String: String]] = []
        for name in map.keys.sorted() {
            guard let s = map[name], let prefixes = lines(s["prefix"]), let body = lines(s["body"]) else { throw PluginError("\(name) needs \"prefix\" and \"body\".") }
            for prefix in prefixes {
                out.append(["name": name, "prefix": prefix, "body": body.joined(separator: "\n"), "description": s["description"] as? String ?? ""])
            }
        }
        return out
    }

    static func parseSettings(_ v: Any, plugin: String) throws -> ([String: Any], [Setting]) {
        guard let d = v as? [String: Any] else { throw PluginError("must be an object with \"defaults\" and/or \"declare\".") }
        guard let defaults = d["defaults"] as? [String: Any] ?? (d["defaults"] == nil ? [:] : nil) else { throw PluginError("\"defaults\" must be an object.") }
        guard let declare = d["declare"] as? [[String: Any]] ?? (d["declare"] == nil ? [] : nil) else { throw PluginError("\"declare\" must be a list of objects.") }
        return (defaults, try declare.map { try setting($0, plugin: plugin) })
    }

    /// A setting declared by a plugin, in the same shape as the app's own (Core/Settings.swift).
    static func setting(_ d: [String: Any], plugin: String) throws -> Setting {
        guard let key = d["key"] as? String, key.hasPrefix(plugin + "."), key.count > plugin.count + 1 else {
            throw PluginError("a declared setting's \"key\" must start with \"\(plugin).\".")
        }
        let title = d["title"] as? String ?? key, detail = d["description"] as? String ?? ""
        guard let value = d["default"] else { throw PluginError("\(key) needs a \"default\".") }
        var range: ClosedRange<Double>?
        if let r = d["range"] {
            guard let r = r as? [Double], r.count == 2, r[0] <= r[1] else { throw PluginError("\(key): \"range\" must be [lowest, highest].") }
            range = r[0]...r[1]
        }
        // Checked by a stand-in with the same rules, so the default is held to them as a value in settings.json is.
        func checked<V>(_ probe: SettingKey<V>) throws -> V {
            switch probe.check(value) {
            case .success(let v): return probe.read(v)!
            case .failure(let p): throw PluginError("the default of \(key) \(p.reason).")
            }
        }
        let wide = -1e15...1e15
        switch d["kind"] as? String {
        case "bool": return Setting.bool(key, try checked(Setting.bool(key, false, title, detail)), title, detail)
        case "int":
            let r = Int((range ?? wide).lowerBound)...Int((range ?? wide).upperBound)
            return Setting.int(key, try checked(Setting.int(key, r.lowerBound, title, detail, in: r)), title, detail, in: r)
        case "double":
            let r = range ?? wide
            return Setting.double(key, try checked(Setting.double(key, r.lowerBound, title, detail, in: r)), title, detail, in: r)
        case "string": return Setting.string(key, try checked(Setting.string(key, "", title, detail)), title, detail)
        case "choice":
            guard let options = d["options"] as? [String], !options.isEmpty else { throw PluginError("\(key): a choice needs \"options\".") }
            return Setting.choice(key, try checked(Setting.choice(key, options[0], title, detail, options: options)), title, detail, options: options)
        case "list": return Setting.list(key, try checked(Setting.list(key, [], title, detail)), title, detail)
        case "map": return Setting.map(key, try checked(Setting.map(key, [:], title, detail)), title, detail)
        default: throw PluginError("\(key): \"kind\" must be bool, int, double, string, choice, list or map.")
        }
    }

    static func parseKeys(_ v: Any) throws -> [String: String] {
        guard let map = v as? [String: String] else { throw PluginError("must map command ids to shortcuts.") }
        for (id, keys) in map where Shortcut(keys) == nil && !keys.isEmpty { throw PluginError("\(id): \"\(keys)\" is not a shortcut, like \"ctrl+alt+t\".") }
        return map
    }
}
