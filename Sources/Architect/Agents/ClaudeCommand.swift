import Foundation

/// The command a project starts Claude Code with: `claude`, or the user's own alias, function or script for it,
/// such as `claude-personal` for a second account.
enum ClaudeCommand {
    static let standard = "claude"

    /// Trimmed, "" for the standard command, or nil when it is not one command name. Nothing else is ever typed
    /// into a shell.
    static func clean(_ text: String) -> String? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty || t == standard { return "" }
        return t.range(of: #"^[A-Za-z0-9_][A-Za-z0-9_.-]*$"#, options: .regularExpression) == nil ? nil : t
    }

    /// A shell that knows the command, even when the app was started from Finder. Interactive, because ~/.zshrc
    /// is where aliases live, and often the PATH to `claude` itself (the installer puts it in ~/.local/bin).
    static func shell(_ script: String) -> Process {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/zsh")
        p.arguments = ["-lic", script]
        p.environment = own(ProcessInfo.processInfo.environment)
        p.standardInput = FileHandle.nullDevice; p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        return p
    }

    /// The environment without what a Claude Code session that started the app put in it. Above all its
    /// CLAUDE_CONFIG_DIR: when the app is run from `claude-personal`, plain `claude` must still mean ~/.claude.
    static func own(_ env: [String: String]) -> [String: String] {
        env.filter { key, _ in !(key == "CLAUDECODE" || key == "CLAUDE_CONFIG_DIR" || key == "CLAUDE_PID" || key.hasPrefix("CLAUDE_CODE_")) }
    }

    /// The folder the command keeps Claude Code's data in: transcripts, the user's commands, agents and plugins.
    /// Asks the shell the first time a command is seen, so call it off the main actor. `claude` itself always
    /// uses ~/.claude, whatever the app inherited.
    static func configDir(_ command: String) -> String {
        custom(command) ?? NSHomeDirectory() + "/.claude"
    }

    /// The file with Claude Code's own settings, where it keeps the MCP servers of each folder.
    static func configFile(_ command: String) -> String {
        custom(command).map { $0 + "/.claude.json" } ?? NSHomeDirectory() + "/.claude.json"
    }

    /// The CLAUDE_CONFIG_DIR an alias or function sets for `claude`, or nil when it sets none.
    private static func custom(_ command: String) -> String? {
        guard command != standard, clean(command) == command else { return nil }
        lock.lock(); defer { lock.unlock() }
        if let known = dirs[command] { return known.isEmpty ? nil : known }
        let dir = parse(run(probe(command)))
        dirs[command] = dir ?? ""
        return dir
    }

    private static let lock = NSLock()
    private static var dirs: [String: String] = [:]
    private static let mark = "ARCHITECT_CONFIG_DIR="

    /// Runs the command with `claude` swapped for a function that prints the folder, so Claude Code never starts.
    /// Only an alias or function that mentions claude is run: a script would start the real thing.
    static func probe(_ command: String) -> String {
        "function claude { print -r -- \"\(mark)$CLAUDE_CONFIG_DIR\" }\n"
            + "if [[ \"${aliases[\(command)]}${functions[\(command)]}\" == *claude* ]]; then\n\(command)\nfi"
    }

    /// The folder in what the probe printed. The shell's own startup output may come before it.
    static func parse(_ output: String) -> String? {
        for line in output.split(whereSeparator: \.isNewline).reversed() {
            guard let r = line.range(of: mark) else { continue }
            let dir = String(line[r.upperBound...])
            return dir.hasPrefix("/") ? dir : nil
        }
        return nil
    }

    /// The user's own commands for Claude: aliases and functions that run `claude`, and programs named claude-….
    /// Asks the shell, so call it off the main actor.
    static func installed() -> [String] { names(run(list)) }

    private static let nameMark = "ARCHITECT_CLAUDE="
    private static let list = """
        for k in ${(k)aliases}; do [[ " ${aliases[$k]} " == *[[:space:]/]claude[[:space:]]* ]] && print -r -- "\(nameMark)$k"; done
        for k in ${(k)functions}; do [[ $k != _* && " ${functions[$k]} " == *[[:space:]/]claude[[:space:]]* ]] && print -r -- "\(nameMark)$k"; done
        for k in ${(k)commands[(I)claude-*]}; do print -r -- "\(nameMark)$k"; done
        """

    /// The commands in what the list printed, without `claude` itself and names we would not run.
    static func names(_ output: String) -> [String] {
        let all = output.split(whereSeparator: \.isNewline).compactMap { line in
            line.range(of: nameMark).flatMap { clean(String(line[$0.upperBound...])) }
        }
        return Set(all).subtracting([""]).sorted()
    }

    /// What to offer for a project: `claude`, then the commands other projects use, then the rest found on this Mac.
    static func choices(used: [String], found: [String]) -> [String] {
        var seen = Set<String>()
        return ([standard] + Set(used).sorted() + found).filter { seen.insert($0).inserted }
    }

    private static func run(_ script: String) -> String {
        let p = shell(script), pipe = Pipe()
        p.standardOutput = pipe
        guard (try? p.run()) != nil else { return "" }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }
}
