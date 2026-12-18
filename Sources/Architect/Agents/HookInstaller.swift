import Foundation

/// Merges our hooks into a project's `.claude/settings.local.json` and removes them again, leaving every other
/// key and hook alone. Our entries are recognised by the socket file name inside the command.
enum HookInstaller {
    static let marker = "hooks.sock"
    static let mcpPermission = "mcp__\(McpServer.name)"
    /// Event, matcher, and whether it only counts in our own terminals. Every event that fires starts a shell, and
    /// unless `ours` stops it outside our terminals, `cat` and `nc` too. SessionStart hands the agent the board (see
    /// Store.sessionStart); the `ours` ones set a terminal's status (see WorkState), and Stop and Notification also
    /// become notifications (see Notices), which the owner does not want for a Claude they run elsewhere.
    /// Interrupt (Esc, or a refused permission) and StopFailure (an API error) end a turn without Stop.
    static let events: [(name: String, matcher: String?, ours: Bool)] = [
        ("PostToolUse", "TodoWrite|TaskCreate|TaskUpdate|ExitPlanMode", false), ("SubagentStop", nil, false), ("SessionStart", nil, false),
        ("UserPromptSubmit", nil, true), ("Stop", nil, true), ("StopFailure", nil, true), ("Interrupt", nil, true),
        ("Notification", "permission_prompt|elicitation_dialog|agent_needs_input", true),
    ]
    /// In front of a command: skips it outside our terminals, which the daemon starts with this TERM_PROGRAM.
    static let onlyOurs = "[ \"$TERM_PROGRAM\" != Architect ] || "

    /// Sends the payload wrapped with the id of the terminal it runs in (ARCHITECT_TERMINAL_ID, set by the daemon;
    /// empty elsewhere), see HookServer. Prints what the app answers, which is nothing except for SessionStart. Always
    /// exits 0, and prints nothing when the app is not listening.
    static func command(socket: String = HookServer.socketPath) -> String {
        "{ printf '{\"architect_terminal\":\"%s\",\"architect_hook\":' \"$ARCHITECT_TERMINAL_ID\"; /bin/cat; printf '}'; } 2>/dev/null"
            + " | /usr/bin/nc -U -w 2 '\(socket.replacingOccurrences(of: "'", with: "'\\''"))' 2>/dev/null || true"
    }

    static func settingsURL(project path: String) -> URL {
        URL(fileURLWithPath: path).appendingPathComponent(".claude/settings.local.json")
    }

    static func install(project path: String, command: String = command()) {
        guard FileManager.default.fileExists(atPath: path) else { return }
        install(settingsAt: settingsURL(project: path), command: command)
        registerMcp(project: path, add: true)
    }

    static func uninstall(project path: String) {
        uninstall(settingsAt: settingsURL(project: path))
        registerMcp(project: path, add: false)
    }

    /// Adds or removes our MCP server for one folder in Claude Code's local scope (private to this user and
    /// folder, kept in ~/.claude.json) through the `claude` CLI. Runs in the background; does nothing when the
    /// registration is already as wanted.
    static func registerMcp(project path: String, add: Bool) {
        registrations.async { register(path, add) }
    }

    /// One at a time, in order: every `claude mcp` call rewrites the same ~/.claude.json.
    private static let registrations = DispatchQueue(label: "architect.mcp-registration")

    private static func register(_ path: String, _ add: Bool) {
        guard let exe = Bundle.main.executablePath else { return }
        let home = ProcessInfo.processInfo.environment["ARCHITECT_HOME"]
        // Reading Claude Code's file only to skip needless work; all writing goes through its CLI.
        let config = (try? Data(contentsOf: URL(fileURLWithPath: NSHomeDirectory() + "/.claude.json")))
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        let server = (((config?["projects"] as? [String: Any])?[path] as? [String: Any])?["mcpServers"] as? [String: Any])?[McpServer.name] as? [String: Any]
        let current = server != nil && server?["command"] as? String == exe && (server?["env"] as? [String: String])?["ARCHITECT_HOME"] == home
        if add ? current : server == nil { return }
        func quote(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
        var script = "claude mcp remove --scope local \(McpServer.name) >/dev/null 2>&1"
        if add {
            script += "; claude mcp add --scope local \(McpServer.name)" + (home.map { " -e ARCHITECT_HOME=" + quote($0) } ?? "")
                + " -- " + quote(exe) + " --mcp"
        }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/zsh")
        p.arguments = ["-lc", script]  // a login shell, so `claude` is found even when the app was started from Finder
        p.currentDirectoryURL = URL(fileURLWithPath: path)
        p.standardInput = FileHandle.nullDevice; p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return }
        p.waitUntilExit()
    }

    static func install(settingsAt url: URL, command: String) {
        guard var root = load(url) else { return }
        var hooks = root["hooks"] as? [String: Any] ?? [:]
        if root["hooks"] != nil, root["hooks"] as? [String: Any] == nil { return warn(url) }
        for (event, matcher, ours) in events {
            guard var groups = strip(hooks[event]) else { return warn(url) }
            var group: [String: Any] = ["hooks": [["type": "command", "command": (ours ? onlyOurs : "") + command]]]
            if let matcher { group["matcher"] = matcher }
            groups.append(group)
            hooks[event] = groups
        }
        root["hooks"] = hooks
        // our MCP tools run without a permission prompt in this folder
        var permissions = root["permissions"] as? [String: Any] ?? [:]
        var allow = permissions["allow"] as? [Any] ?? []
        if !allow.contains(where: { $0 as? String == mcpPermission }) { allow.append(mcpPermission) }
        permissions["allow"] = allow
        root["permissions"] = permissions
        write(root, to: url)
    }

    static func uninstall(settingsAt url: URL) {
        guard FileManager.default.fileExists(atPath: url.path), var root = load(url),
              var hooks = root["hooks"] as? [String: Any] else { return }
        for event in hooks.keys {
            guard let groups = strip(hooks[event]) else { continue }
            hooks[event] = groups.isEmpty ? nil : groups
        }
        root["hooks"] = hooks.isEmpty ? nil : hooks
        if var permissions = root["permissions"] as? [String: Any], var allow = permissions["allow"] as? [Any] {
            allow.removeAll { $0 as? String == mcpPermission }
            permissions["allow"] = allow.isEmpty ? nil : allow
            root["permissions"] = permissions.isEmpty ? nil : permissions
        }
        // ponytail: an object left empty is deleted, even if the user had created that empty file themselves
        if root.isEmpty { try? FileManager.default.removeItem(at: url) } else { write(root, to: url) }
    }

    /// The groups without our commands, or nil if `value` is not the expected array of groups.
    private static func strip(_ value: Any?) -> [[String: Any]]? {
        guard let value else { return [] }
        guard let groups = value as? [[String: Any]] else { return nil }
        return groups.compactMap { group in
            guard let list = group["hooks"] as? [[String: Any]] else { return group }
            let kept = list.filter { !(($0["command"] as? String)?.contains(marker) ?? false) }
            if kept.count == list.count { return group }
            if kept.isEmpty { return nil }
            var g = group; g["hooks"] = kept; return g
        }
    }

    /// nil means "do not touch": the file exists but is not a JSON object. A missing file is an empty object.
    private static func load(_ url: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: url) else { return [:] }
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { warn(url); return nil }
        return obj
    }

    private static func write(_ root: [String: Any], to url: URL) {
        guard let data = try? JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) else { return }
        if let old = try? Data(contentsOf: url), let o = try? JSONSerialization.jsonObject(with: old) as? [String: Any],
           NSDictionary(dictionary: o).isEqual(to: root) { return }  // unchanged: do not touch the file at every launch
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }

    private static func warn(_ url: URL) { fputs("architect: leaving \(url.path) alone, it is not the JSON we expect\n", stderr) }
}
