import Foundation

/// Getting plugins onto disk and off it: clone, update, link, remove, export. Every call blocks; call it off the main
/// actor. Git runs with hooks off and without asking for passwords, and nothing in a plugin's folder is ever run.
enum PluginInstaller {
    /// Nil when `url` may be cloned, else why not. Only https://, ssh:// and git@host:path: no local paths, file://,
    /// or git's ext:: transport, and nothing that git could read as an option.
    static func check(url: String) -> String? {
        let u = url.trimmingCharacters(in: .whitespaces)
        guard !u.isEmpty else { return "Enter the address of a Git repository." }
        guard u.rangeOfCharacter(from: .whitespacesAndNewlines.union(.controlCharacters)) == nil else { return "An address cannot contain spaces." }
        let host: Substring
        if u.hasPrefix("https://") || u.hasPrefix("ssh://") {
            host = u.split(separator: "/", omittingEmptySubsequences: false).dropFirst(2).first?.split(separator: "@").last ?? ""
        } else if u.hasPrefix("git@") {
            host = u.dropFirst(4).prefix { $0 != ":" }
            guard u.dropFirst(4).contains(":") else { return "A git@ address looks like git@github.com:owner/repo.git." }
        } else {
            return "Use an https://, ssh:// or git@ address."
        }
        guard !host.isEmpty, !host.hasPrefix("-") else { return "That address has no usable host name." }
        return nil
    }

    /// Runs git in `dir` with hooks, the file-system monitor and prompts off. `out` is stdout on success and stderr on
    /// failure.
    @discardableResult
    static func git(_ args: [String], in dir: URL) -> (ok: Bool, out: String) {
        let p = Process(), out = Pipe(), err = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        p.arguments = ["-C", dir.path, "-c", "core.hooksPath=/dev/null", "-c", "core.fsmonitor=false"] + args
        p.environment = ProcessInfo.processInfo.environment.merging(["GIT_TERMINAL_PROMPT": "0"]) { $1 }
        p.standardOutput = out
        p.standardError = err
        p.standardInput = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return (false, "git could not be started.") }
        // ponytail: stdout to the end before stderr, as Git.run; the calls here are quiet (--quiet) and small, and
        // would stall only if git wrote more than a pipe buffer (64 KB) of errors first.
        let o = out.fileHandleForReading.readDataToEndOfFile()
        let e = err.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        let ok = p.terminationStatus == 0
        return (ok, String(decoding: ok ? o : e, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// Clones the newest commit of `url` into `dest`, which must not exist. The URL comes after `--`. Callers check
    /// it with `check(url:)` first; the self-test clones a local folder.
    static func clone(_ url: String, to dest: URL) -> String? {
        let r = git(["clone", "--depth", "1", "--quiet", "--", url, dest.path], in: dest.deletingLastPathComponent())
        return r.ok ? nil : "Could not clone it: " + (r.out.isEmpty ? "git failed." : r.out)
    }

    /// A fresh hidden folder in `root` for a clone: on the same disk as the plugins, so moving it in is a rename.
    /// Hidden folders are not read as plugins.
    static func incoming(in root: URL) -> URL {
        let dir = root.appendingPathComponent(".incoming", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent(UUID().uuidString, isDirectory: true)
    }

    /// `path` inside a clone, when it is a folder there that is not a link and stays inside the clone once links are
    /// followed.
    static func subfolder(_ clone: URL, _ path: String) -> URL? {
        let dir = clone.appendingPathComponent(path, isDirectory: true)
        let real = dir.resolvingSymlinksInPath().standardizedFileURL.path, base = clone.resolvingSymlinksInPath().standardizedFileURL.path
        var isDir: ObjCBool = false
        guard real.hasPrefix(base + "/"), (try? FileManager.default.destinationOfSymbolicLink(atPath: dir.path)) == nil,
              FileManager.default.fileExists(atPath: real, isDirectory: &isDir), isDir.boolValue else { return nil }
        return dir
    }

    /// The clone in `<root>/.incoming` that `url` is, or is in.
    static func incomingTop(of url: URL, in root: URL) -> URL? {
        let base = root.appendingPathComponent(".incoming", isDirectory: true).standardizedFileURL.path
        let path = url.standardizedFileURL.path
        guard path.hasPrefix(base + "/"), let first = path.dropFirst(base.count + 1).split(separator: "/").first, first != ".." else { return nil }
        return URL(fileURLWithPath: base, isDirectory: true).appendingPathComponent(String(first), isDirectory: true)
    }

    /// Moves a checked clone or folder into place as `<root>/<name>`. An installed plugin of that name is removed
    /// first when `replace`, else it is refused.
    static func place(_ source: URL, name: String, in root: URL, replace: Bool, discard: (URL) throws -> Void = trash) -> String? {
        guard PluginManifest.validName(name) else { return "\"\(name)\" is not a usable plugin name." }
        let dest = root.appendingPathComponent(name, isDirectory: true)
        if exists(dest) {
            guard replace else { return "A plugin named \(name) is already installed." }
            if let why = remove(dest, in: root, discard: discard) { return why }
        }
        do { try FileManager.default.moveItem(at: source, to: dest) } catch { return error.localizedDescription }
        return nil
    }

    /// Adds a folder elsewhere as `<root>/<name>`, a link to it, for working on a plugin: edits show after Reload.
    static func link(_ folder: URL, name: String, in root: URL, replace: Bool, discard: (URL) throws -> Void = trash) -> String? {
        guard PluginManifest.validName(name) else { return "\"\(name)\" is not a usable plugin name." }
        let dest = root.appendingPathComponent(name, isDirectory: true)
        if exists(dest) {
            guard replace else { return "A plugin named \(name) is already installed." }
            if let why = remove(dest, in: root, discard: discard) { return why }
        }
        do { try FileManager.default.createSymbolicLink(at: dest, withDestinationURL: folder) } catch { return error.localizedDescription }
        return nil
    }

    /// True for a file, folder or link at `url`, also a link that points nowhere.
    static func exists(_ url: URL) -> Bool { (try? FileManager.default.attributesOfItem(atPath: url.path)) != nil }

    static func trash(_ url: URL) throws { try FileManager.default.trashItem(at: url, resultingItemURL: nil) }

    /// The folder that may be removed for `path`: one level inside `root` once every link is followed. Nil for
    /// anything else, `root` itself included: nothing outside the plugins folder is ever removed.
    static func removable(_ path: URL, in root: URL) -> URL? {
        let base = root.resolvingSymlinksInPath().standardizedFileURL.path
        let real = path.resolvingSymlinksInPath().standardizedFileURL
        guard real.deletingLastPathComponent().path == base, real.path != base else { return nil }
        return real
    }

    /// Removes an installed plugin. A link added with "Add Local Folder…" is only unlinked: the folder it points to
    /// is not touched. Anything else goes to the Trash, and only if `removable` allows it.
    static func remove(_ path: URL, in root: URL, discard: (URL) throws -> Void = trash) -> String? {
        let fm = FileManager.default, base = root.resolvingSymlinksInPath().standardizedFileURL.path
        if (try? fm.destinationOfSymbolicLink(atPath: path.path)) != nil {
            guard path.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL.path == base else { return "That is not in the plugins folder." }
            do { try fm.removeItem(at: path) } catch { return error.localizedDescription }  // removes the link itself
            return nil
        }
        guard let target = removable(path, in: root) else { return "That is not in the plugins folder, so it was not removed." }
        do { try discard(target) } catch { return error.localizedDescription }
        return nil
    }

    // MARK: Update

    /// What `git fetch` brought: the commit, and its plugin.json, commands.json and keys.json, read with `git show` so
    /// nothing is checked out before the owner agrees. Nil fetched means it is up to date.
    struct Fetched {
        var commit: String
        var manifest: PluginManifest
        var commands: [PluginCommand]
        var keys: [String: String]
    }

    static func fetch(_ folder: URL) -> Result<Fetched?, PluginError> {
        let r = git(["fetch", "--depth", "1", "--quiet", "origin", "HEAD"], in: folder)
        guard r.ok else { return .failure(PluginError("Could not fetch: " + r.out)) }
        let head = git(["rev-parse", "HEAD"], in: folder).out, new = git(["rev-parse", "FETCH_HEAD"], in: folder)
        guard new.ok else { return .failure(PluginError("Could not read what was fetched.")) }
        if new.out == head { return .success(nil) }
        let manifest = git(["show", "FETCH_HEAD:plugin.json"], in: folder)
        guard manifest.ok else { return .failure(PluginError("The new version has no plugin.json.")) }
        do {
            let m = try PluginManifest.parse(Data(manifest.out.utf8))
            func file(_ name: String) throws -> Any? {
                let r = git(["show", "FETCH_HEAD:" + name], in: folder)
                return r.ok ? try JSONSerialization.jsonObject(with: Data(r.out.utf8)) : nil
            }
            let commands = try file("commands.json").map(Plugin.parseCommands) ?? []
            let keys = try file("keys.json").map(Plugin.parseKeys) ?? [:]
            return .success(Fetched(commit: new.out, manifest: m, commands: commands, keys: keys))
        } catch {
            return .failure(PluginError("The new version cannot be used: \(error)"))
        }
    }

    /// Moves the plugin's own folder to the fetched commit, dropping any local edits in it.
    static func switchTo(_ commit: String, in folder: URL) -> String? {
        let r = git(["reset", "--hard", "--quiet", commit], in: folder)
        return r.ok ? nil : "Could not update: " + r.out
    }

    // MARK: Export

    /// Writes the owner's custom themes, shortcuts and changed settings as a new plugin folder at `dest`, named after it.
    static func export(to dest: URL, prefs: Preferences) -> String? {
        let name = dest.lastPathComponent
        guard PluginManifest.validName(name) else { return "Name the folder with lowercase letters, digits and dashes, like my-setup." }
        guard !exists(dest) else { return "\(dest.path) already exists." }
        let fm = FileManager.default
        func write(_ rel: String, _ value: Any) throws {
            let url = dest.appendingPathComponent(rel)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            guard let data = Preferences.json(value as? [String: Any] ?? [:]) else { throw PluginError("\(rel) could not be written.") }
            try data.write(to: url, options: .atomic)
        }
        do {
            try write("plugin.json", ["name": name, "title": "My Setup", "version": "1.0.0",
                                      "description": "Themes, shortcuts and settings exported from Architect."])
            for (i, t) in prefs.custom.enumerated() {
                let object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(t))
                try write("themes/theme-\(i + 1).json", object)
            }
            let keys = prefs[.keys]
            if !keys.isEmpty { try write("keys.json", keys) }
            var defaults: [String: Any] = [:]
            for s in Setting.builtIn where s.key != Setting.keys.key && prefs.isSet(s.key) { defaults[s.key] = prefs.value(s).json }
            if !defaults.isEmpty { try write("settings.json", ["defaults": defaults]) }
        } catch {
            return error.localizedDescription
        }
        return nil
    }
}
