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

    /// The line typed into the new terminal, and the prompt that the file at `file` has to hold for it. `session`
    /// is the id Claude Code gives the session, so it can be resumed (see Resume).
    static func launch(_ with: String, prompt: String, file: String, claude: String = ClaudeCommand.standard, session: UUID? = nil) -> (line: String, text: String) {
        let with = clean(with) ?? ""
        let claude = ClaudeCommand.clean(claude).flatMap { $0.isEmpty ? nil : $0 } ?? ClaudeCommand.standard
        let path = "'" + file.replacingOccurrences(of: "'", with: "'\\''") + "'"
        let agent = with.isEmpty || with.hasPrefix("/") ? "" : "--agent '\(with)' "
        // "--": a task whose title starts with a dash is still the prompt, not an option.
        let id = session.map { "--session-id \($0.uuidString.lowercased()) " } ?? ""
        return ("\(claude) \(id)\(agent)-- \"$(cat \(path); rm -f \(path))\"\n", with.hasPrefix("/") ? with + " " + prompt : prompt)
    }

    /// The slash commands and agents of the project, of the user, and of the user's enabled plugins. Skills are left
    /// out; one can be typed. Reads Claude Code's own files, so anything unexpected there only makes the lists shorter.
    /// `config` is the user's Claude Code folder (see ClaudeCommand.configDir).
    static func choices(in root: String, config: String) -> (commands: [String], agents: [String]) {
        var commands: [String] = [], agents: [String] = []
        func add(_ items: [ClaudeItem], plugin: String? = nil) {
            for item in items where item.kind != .skill {
                let name = (plugin.map { $0 + ":" } ?? "") + (item.kind == .command ? String(item.name.dropFirst()) : item.name)
                guard clean(name) != nil else { continue }
                if item.kind == .command { if !commands.contains("/" + name) { commands.append("/" + name) } }
                else if !agents.contains(name) { agents.append(name) }
            }
        }
        func json(_ file: String) -> [String: Any] {
            (try? JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: config + "/" + file)))) as? [String: Any] ?? [:]
        }
        if let (far, id) = Far.project(root) {
            add(far.claudeItems(id, all: true))
            return (commands, agents)
        }
        add(ClaudeScan.scan(root))
        add(ClaudeScan.scan(base: config))
        let enabled = json("settings.json")["enabledPlugins"] as? [String: Any] ?? [:]
        let installed = json("plugins/installed_plugins.json")["plugins"] as? [String: Any] ?? [:]
        for key in installed.keys.sorted() where enabled[key] as? Bool == true {
            guard let path = (installed[key] as? [[String: Any]])?.first?["installPath"] as? String else { continue }
            add(ClaudeScan.scan(base: path), plugin: String(key.prefix { $0 != "@" }))
        }
        return (commands, agents)
    }
}
