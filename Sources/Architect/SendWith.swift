import Foundation

/// How "Send to dev" starts Claude on a task: "" is plain Claude, "/work" a slash command that gets the task as its
/// text, and any other name an agent (`claude --agent`).
enum SendWith {
    /// Trimmed, or nil when it is not a name Claude Code could have. Nothing else is ever typed into the shell.
    static func clean(_ text: String) -> String? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.range(of: #"^(/?[A-Za-z0-9_][A-Za-z0-9_.:-]*)?$"#, options: .regularExpression) == nil ? nil : t
    }

    static func label(_ with: String) -> String { with.isEmpty ? "Claude" : with.hasPrefix("/") ? with : with + " agent" }

    /// The line typed into the new terminal, and the prompt that the file at `file` has to hold for it.
    static func launch(_ with: String, prompt: String, file: String) -> (line: String, text: String) {
        let with = clean(with) ?? ""
        let path = "'" + file.replacingOccurrences(of: "'", with: "'\\''") + "'"
        let agent = with.isEmpty || with.hasPrefix("/") ? "" : "--agent '\(with)' "
        // "--": a task whose title starts with a dash is still the prompt, not an option.
        return ("claude \(agent)-- \"$(cat \(path); rm -f \(path))\"\n", with.hasPrefix("/") ? with + " " + prompt : prompt)
    }

    /// The slash commands and agents of the project, of the user, and of the user's enabled plugins. Skills are left
    /// out; one can be typed. Reads Claude Code's own files, so anything unexpected there only makes the lists shorter.
    static func choices(in root: String, home: String = NSHomeDirectory()) -> (commands: [String], agents: [String]) {
        var commands: [String] = [], agents: [String] = []
        func add(_ base: String, plugin: String? = nil) {
            for item in ClaudeScan.scan(base: base) where item.kind != .skill {
                let name = (plugin.map { $0 + ":" } ?? "") + (item.kind == .command ? String(item.name.dropFirst()) : item.name)
                guard clean(name) != nil else { continue }
                if item.kind == .command { if !commands.contains("/" + name) { commands.append("/" + name) } }
                else if !agents.contains(name) { agents.append(name) }
            }
        }
        func json(_ file: String) -> [String: Any] {
            (try? JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: home + "/.claude/" + file)))) as? [String: Any] ?? [:]
        }
        add(root + "/.claude")
        add(home + "/.claude")
        let enabled = json("settings.json")["enabledPlugins"] as? [String: Any] ?? [:]
        let installed = json("plugins/installed_plugins.json")["plugins"] as? [String: Any] ?? [:]
        for key in installed.keys.sorted() where enabled[key] as? Bool == true {
            guard let path = (installed[key] as? [[String: Any]])?.first?["installPath"] as? String else { continue }
            add(path, plugin: String(key.prefix { $0 != "@" }))
        }
        return (commands, agents)
    }
}
