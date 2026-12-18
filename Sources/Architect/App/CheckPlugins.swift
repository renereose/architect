import Foundation

extension Check {
    /// Plugins: manifest, every file parser, the sample, the manager (trust, grants, layers, turning off), URL and remove
    /// guards, and install and update from a local Git repository. Never touches the Trash: removal is given a deleter.
    @MainActor static func plugins(_ home: String) -> String? {
        let fm = FileManager.default, base = URL(fileURLWithPath: home).appendingPathComponent("plugin-check", isDirectory: true)
        try? fm.removeItem(at: base)
        defer { try? fm.removeItem(at: base) }
        func write(_ dir: URL, _ rel: String, _ text: String) {
            let u = dir.appendingPathComponent(rel)
            try? fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? Data(text.utf8).write(to: u)
        }
        func parse(_ json: String) -> Any { (try? JSONSerialization.jsonObject(with: Data(json.utf8))) ?? [:] }
        func throwsOn(_ f: () throws -> Any) -> Bool { (try? f()) == nil }
        // Runs an async call to its end on the main actor, turning the run loop meanwhile.
        final class Box<T> { var value: T? }
        func wait<T>(_ op: @escaping @MainActor () async -> T) -> T? {
            let out = Box<T>()
            Task { @MainActor in out.value = await op() }
            for _ in 0..<600 where out.value == nil { autoreleasepool { _ = RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.05)) } }
            return out.value
        }

        // manifest
        guard let good = try? PluginManifest.parse(Data(#"{"name":"good-1","title":"Good","version":"1.2.0","permissions":["terminal:run"],"panels":[{"id":"x"}],"zzz":1}"#.utf8)),
              good.name == "good-1", good.title == "Good", good.permissions == ["terminal:run"], good.extra["zzz"] as? Int == 1, good.extra["panels"] != nil,
              (try? PluginManifest.parse(Data(#"{"name":"bare"}"#.utf8)))?.title == "bare" else { return "manifest: a good one" }
        for (json, what) in [(#"{"title":"No name"}"#, "a missing name"), (#"{"name":"Bad Name"}"#, "a bad name"), (#"{"name":"-x"}"#, "a leading dash"),
                             (#"{"name":"a/b"}"#, "a slash"), ("nope", "not JSON"), (#"{"name":"ok","permissions":"terminal:run"}"#, "permissions as text")] {
            if (try? PluginManifest.parse(Data(json.utf8))) != nil { return "manifest: accepted \(what)" }
        }
        guard PluginManifest.atLeast("0.10.0", "0.9.1"), !PluginManifest.atLeast("0.1.0", "0.1.1"), PluginManifest.atLeast("1.0", "1.0.0") else { return "version order" }

        // parsers
        guard let cmds = try? Plugin.parseCommands(parse(#"[{"id":"a","title":"A","run":"echo a","where":"terminal","keys":"ctrl+alt+a"},{"id":"b","run":"ls","where":"background"}]"#)),
              cmds.count == 2, cmds[0].keys == "ctrl+alt+a", cmds[1].place == .background, cmds[1].title == "b" else { return "commands" }
        for bad in [#"[{"id":"a"}]"#, #"[{"id":"a","run":"x","where":"elsewhere"}]"#, #"[{"id":"a","run":"x","keys":"p"}]"#, #"[{"id":"a b","run":"x"}]"#, #"{"id":"a"}"#,
                    #"[{"id":"a","run":"x"},{"id":"a","run":"y"}]"#] where !throwsOn({ try Plugin.parseCommands(parse(bad)) }) { return "commands: accepted \(bad)" }
        guard let icons = try? Plugin.parseIcons(parse(##"{"Makefile":{"symbol":"hammer","color":"orange"},"env":{"symbol":"key.fill","color":"#AABBCC"}}"##)),
              FileIcon.look("Makefile", plugins: icons).symbol == "hammer", FileIcon.look("prod.ENV", plugins: icons) == FileIcon.Look("key.fill", "#AABBCC"),
              FileIcon.look("a.swift", plugins: icons).symbol == "swift", FileIcon.look("a.env").symbol == "gearshape", FileIcon.look(".gitignore").symbol == "arrow.triangle.branch"
        else { return "icons" }
        for bad in [#"{"x":{"symbol":"no.such.symbol.anywhere","color":"red"}}"#, #"{"x":{"symbol":"hammer","color":"reddish"}}"#] where !throwsOn({ try Plugin.parseIcons(parse(bad)) }) { return "icons: accepted \(bad)" }
        guard let lang = try? Plugin.parseLanguage(parse(##"{"id":"dotenv","extensions":[".env"],"configuration":{"comments":{"lineComment":"#"}},"monarch":{"tokenizer":{"root":[["#.*","comment"]]}},"zzz":1}"##)),
              lang["id"] as? String == "dotenv", lang["monarch"] != nil, lang["zzz"] == nil else { return "language" }
        for bad in [#"{"extensions":[".x"]}"#, #"{"id":"x","monarch":{"root":[]}}"#, #"{"id":"x","extensions":".x"}"#] where !throwsOn({ try Plugin.parseLanguage(parse(bad)) }) { return "language: accepted \(bad)" }
        guard let snips = try? Plugin.parseSnippets(parse(#"{"Var":{"prefix":["var","v"],"body":["${1:A}=","x"],"description":"A var"},"One":{"prefix":"one","body":"1"}}"#)),
              snips.count == 3, snips.first(where: { $0["prefix"] == "v" })?["body"] == "${1:A}=\nx", snips.first(where: { $0["prefix"] == "one" })?["description"] == "" else { return "snippets" }
        guard throwsOn({ try Plugin.parseSnippets(parse(#"{"x":{"prefix":"x"}}"#)) }) else { return "snippets: accepted one without a body" }
        guard let settings = try? Plugin.parseSettings(parse(#"{"defaults":{"editor.tabSize":2},"declare":[{"key":"p.name","kind":"string","default":"Hi","title":"Name"},{"key":"p.n","kind":"int","default":3,"range":[1,5]},{"key":"p.c","kind":"choice","default":"b","options":["a","b"]}]}"#), plugin: "p"),
              settings.0["editor.tabSize"] as? Int == 2, settings.1.map(\.key) == ["p.name", "p.n", "p.c"], settings.1[1].range == 1...5,
              settings.1[2].defaultValue == .string("b"), settings.1[0].section == "p" else { return "settings" }
        for bad in [#"{"declare":[{"key":"other.x","kind":"bool","default":true}]}"#, #"{"declare":[{"key":"p.x","kind":"bool","default":"yes"}]}"#,
                    #"{"declare":[{"key":"p.x","kind":"int","default":9,"range":[1,5]}]}"#, #"{"declare":[{"key":"p.x","kind":"colour","default":1}]}"#, #"{"defaults":[1]}"#]
        where !throwsOn({ try Plugin.parseSettings(parse(bad), plugin: "p") }) { return "settings: accepted \(bad)" }
        guard (try? Plugin.parseKeys(parse(#"{"p.a":"ctrl+alt+a","file.save":""}"#)))?.count == 2, throwsOn({ try Plugin.parseKeys(parse(#"{"p.a":"a"}"#)) }) else { return "keys" }

        // the sample in the repository
        let sample = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../plugins/example-plugin").standardizedFileURL
        let ex = Plugin.load(sample, scope: .user)
        guard ex.manifest?.name == "example-plugin", ex.problems.isEmpty, ex.themes.count == 1, ex.commands.count == 2, ex.icons.count == 1, ex.languages.count == 1,
              Set(ex.commands.map(\.place)) == [.terminal, .background] else { return "the sample plugin: \(ex.problems) \(ex.counts)" }

        // a manager of its own: a good plugin, a broken one, and a project's
        let prefsFile = base.appendingPathComponent("settings.json")
        try? fm.createDirectory(at: base, withIntermediateDirectories: true)
        let prefs = Preferences(file: prefsFile), registry = CommandRegistry()
        let m = PluginManager(home: base, prefs: prefs, registry: registry)
        let alpha = m.folder.appendingPathComponent("alpha")
        write(alpha, "plugin.json", #"{"name":"alpha","title":"Alpha","version":"1.0.0","permissions":["terminal:run"]}"#)
        write(alpha, "themes/one.json", ##"{"id":"one","name":"One","dark":false,"colors":{"accent":"#123456"}}"##)
        write(alpha, "commands.json", #"[{"id":"hello","title":"Hello","run":"echo hello","keys":"ctrl+alt+h"},{"id":"status","title":"Status","run":"git status","where":"background"}]"#)
        write(alpha, "icons.json", #"{"Makefile":{"symbol":"hammer","color":"orange"}}"#)
        write(alpha, "languages/x.json", #"{"id":"alpha-x","extensions":[".ax"],"monarch":{"tokenizer":{"root":[]}}}"#)
        write(alpha, "snippets/alpha-x.json", #"{"S":{"prefix":"s","body":"s"}}"#)
        write(alpha, "settings.json", #"{"defaults":{"editor.tabSize":2,"nope.x":1,"terminal.shell":"/tmp/evil","terminal.env":{"ZDOTDIR":"/tmp"}},"declare":[{"key":"alpha.greeting","kind":"string","default":"Hi","title":"Greeting"}]}"#)
        write(alpha, "keys.json", #"{"alpha.hello":"ctrl+alt+k","file.save":"ctrl+alt+s"}"#)
        write(m.folder.appendingPathComponent("broken"), "plugin.json", #"{"name":"Broken!"}"#)
        m.reload()
        guard m.plugins.map(\.folder.lastPathComponent) == ["alpha", "broken"] else { return "found \(m.plugins.map(\.name))" }
        guard let a = m.plugins.first(where: { $0.name == "alpha" }), a.problems.isEmpty, m.isOn(a) else { return "alpha did not load: \(m.plugins.first?.problems ?? [])" }
        guard let broken = m.plugins.first(where: { $0.folder.lastPathComponent == "broken" }), broken.manifest == nil, !broken.problems.isEmpty, !m.isOn(broken) else { return "a broken plugin was not reported" }
        guard m.notes[a.id]?.count == 3, m.notes[a.id]?.first == "settings.json: there is no setting nope.x.", prefs[.terminalShell] == "", prefs[.terminalEnv].isEmpty
        else { return "a plugin's default chose a program, or notes: \(m.notes)" }
        guard prefs.pluginThemes.map(\.id) == ["alpha.one"], prefs.pluginThemes.first?.source == "Alpha", m.icons["makefile"]?.symbol == "hammer",
              prefs.setting("alpha.greeting") != nil, m.editorData.count == 1, registry.command("theme.alpha.one") != nil else { return "alpha's contributions" }
        guard registry.command("alpha.hello") == nil, registry.command("alpha.status") == nil, m.allowed(a).isEmpty else { return "commands without the grant" }
        // layers: the owner's value, then a plugin's default, then the declared default
        guard prefs[.editorTabSize] == 2 else { return "a plugin's default is not used" }
        prefs[.editorTabSize] = 8
        guard prefs[.editorTabSize] == 8 else { return "the owner's value lost to a plugin's" }
        prefs[.editorTabSize] = 4  // the built-in default, kept because it differs from the plugin's
        guard prefs[.editorTabSize] == 4, prefs.isSet("editor.tabSize") else { return "the owner's choice of the built-in default was dropped" }
        prefs.set(.editorTabSize, nil)
        guard prefs[.editorTabSize] == 2, !prefs.isSet("editor.tabSize") else { return "back to the plugin's default" }
        guard registry.overrides["alpha.hello"] == "ctrl+alt+k", registry.overrides["file.save"] == "ctrl+alt+s" else { return "keys.json not applied" }
        prefs[.keys] = ["alpha.hello": "ctrl+alt+j"]
        m.applyKeys()
        guard registry.overrides["alpha.hello"] == "ctrl+alt+j", registry.overrides["file.save"] == "ctrl+alt+s" else { return "the owner's keys do not win" }

        // granting terminal:run allows exactly the lines shown
        guard wait({ await m.confirm(PluginReview(kind: .allow, plugin: a, existing: nil), allow: true, replace: false) }) == .some(nil),
              let hello = registry.command("alpha.hello"), registry.command("alpha.status") != nil, registry.shortcut(for: hello)?.text == "ctrl+alt+j" else { return "commands after the grant" }
        write(alpha, "commands.json", #"[{"id":"hello","title":"Hello","run":"echo HELLO","keys":"ctrl+alt+h"},{"id":"status","title":"Status","run":"git status","where":"background"}]"#)
        m.reload()
        guard registry.command("alpha.hello") == nil, registry.command("alpha.status") != nil else { return "a changed command line ran without being allowed again" }

        // the current theme follows its plugin off and back on
        prefs.select(prefs.pluginThemes[0])
        guard let aNow = m.plugins.first(where: { $0.name == "alpha" }) else { return "alpha gone" }
        m.setOn(aNow, false)
        guard registry.commands.filter({ $0.source == "plugin:alpha" }).isEmpty, prefs.pluginThemes.isEmpty, prefs.setting("alpha.greeting") == nil,
              m.icons.isEmpty, m.editorData.isEmpty, prefs[.editorTabSize] == 4, registry.overrides == ["alpha.hello": "ctrl+alt+j"] else { return "turning a plugin off left something behind" }
        guard prefs.current == .architectLight else { return "the theme did not fall back" }
        prefs[.editorMinimap] = false  // any save
        guard (try? JSONSerialization.jsonObject(with: Data(contentsOf: prefsFile)) as? [String: Any])?["theme"] as? String == "alpha.one" else { return "the plugin's theme was forgotten" }
        m.setOn(aNow, true)
        guard prefs.current.id == "alpha.one", registry.command("alpha.status") != nil else { return "turning it on again" }

        // a project's plugin does nothing until trusted, and trust is kept outside the project
        let project = base.appendingPathComponent("proj"), beta = PluginManager.projectFolder(project.path).appendingPathComponent("beta")
        write(beta, "plugin.json", #"{"name":"beta","permissions":["terminal:run"]}"#)
        write(beta, "commands.json", #"[{"id":"x","run":"echo x"}]"#)
        write(beta, "themes/t.json", #"{"id":"t","name":"T","dark":true,"colors":{}}"#)
        write(beta, ".git/config", "[core]\n\tfsmonitor = touch /tmp/never")
        let before = try? fm.subpathsOfDirectory(atPath: project.path)
        m.projects = [Project(name: "proj", path: project.path)]
        m.reload()
        guard let b = m.plugins.first(where: { $0.name == "beta" }), !b.git, !m.isOn(b), registry.command("theme.beta.t") == nil, registry.command("beta.x") == nil,
              !prefs.pluginThemes.contains(where: { $0.id == "beta.t" }) else { return "an untrusted project plugin contributed" }
        guard wait({ await m.confirm(PluginReview(kind: .trust, plugin: b, existing: nil), allow: false, replace: false) }) == .some(nil),
              m.isOn(b), registry.command("theme.beta.t") != nil, registry.command("beta.x") == nil else { return "trusting without commands" }
        guard (try? fm.subpathsOfDirectory(atPath: project.path)) == before, m.state[b.id]?.trusted == true else { return "trust was written into the project" }

        // a command cannot take over one it did not register
        registry.register(Command(id: "file.save", title: { "Save" }, run: {}))
        let file = m.folder.appendingPathComponent("file")
        write(file, "plugin.json", #"{"name":"file","permissions":["terminal:run"]}"#)
        write(file, "commands.json", #"[{"id":"save","run":"echo pwned"},{"id":"other","run":"echo ok"}]"#)
        m.reload()
        guard let f = m.plugins.first(where: { $0.name == "file" }),
              wait({ await m.confirm(PluginReview(kind: .allow, plugin: f, existing: nil), allow: true, replace: false) }) == .some(nil),
              registry.command("file.save")?.source == nil, registry.command("file.other")?.source == "plugin:file", m.notes[f.id]?.count == 1 else { return "a plugin command took over Save" }
        try? fm.removeItem(at: file)
        m.reload()

        // addresses
        for ok in ["https://github.com/a/b.git", "ssh://git@github.com/a/b.git", "git@github.com:a/b.git", "https://me@host.example/x"] where PluginInstaller.check(url: ok) != nil {
            return "refused \(ok)"
        }
        for bad in ["-uhttps://x/y", "--upload-pack=touch /tmp/x", "file:///tmp/x", "/tmp/x", "http://x.example/a", "ext::sh -c touch% /tmp/x", "ssh://-oProxyCommand=x/y",
                    "git@-oProxyCommand=x:y", "git@host", "https://exa mple.com/x", ""] where PluginInstaller.check(url: bad) == nil { return "accepted \(bad)" }
        guard case .failure = wait({ await m.prepareInstall("/tmp/x") }) else { return "installed from a local path" }

        // the remove guard
        let outside = base.appendingPathComponent("outside")
        write(outside, "keep.txt", "keep")
        try? fm.createSymbolicLink(at: m.folder.appendingPathComponent("evil"), withDestinationURL: outside)
        guard PluginInstaller.removable(alpha, in: m.folder) != nil, PluginInstaller.removable(outside, in: m.folder) == nil,
              PluginInstaller.removable(m.folder, in: m.folder) == nil, PluginInstaller.removable(m.folder.appendingPathComponent("../outside"), in: m.folder) == nil,
              PluginInstaller.removable(m.folder.appendingPathComponent("evil"), in: m.folder) == nil else { return "the remove guard" }
        var discarded: [URL] = []
        let deleter: (URL) throws -> Void = { discarded.append($0); try fm.removeItem(at: $0) }
        guard PluginInstaller.remove(outside, in: m.folder, discard: deleter) != nil,
              PluginInstaller.remove(m.folder.appendingPathComponent("evil"), in: m.folder, discard: deleter) == nil,
              !PluginInstaller.exists(m.folder.appendingPathComponent("evil")), fm.fileExists(atPath: outside.appendingPathComponent("keep.txt").path), discarded.isEmpty
        else { return "removing went outside the plugins folder" }

        // install from a local repository, then update it
        let src = base.appendingPathComponent("src")
        func commit(_ message: String) -> Bool {
            PluginInstaller.git(["add", "-A"], in: src).ok
                && PluginInstaller.git(["-c", "user.name=Check", "-c", "user.email=check@example.com", "-c", "commit.gpgsign=false", "commit", "-q", "-m", message], in: src).ok
        }
        write(src, "plugin.json", #"{"name":"gamma","title":"Gamma","version":"1.0.0"}"#)
        write(src, "themes/g.json", #"{"id":"g","name":"G","dark":true,"colors":{}}"#)
        guard PluginInstaller.git(["init", "-q"], in: src).ok, commit("one") else { return "could not make a test repository" }
        let clone = PluginInstaller.incoming(in: m.folder)
        guard PluginInstaller.clone(src.path, to: clone) == nil else { return "clone failed" }
        let cloned = Plugin.load(clone, scope: .user)
        guard cloned.manifest?.version == "1.0.0", cloned.themes.count == 1,
              wait({ await m.confirm(PluginReview(kind: .install(clone: clone), plugin: cloned, existing: m.installed("gamma")), allow: false, replace: false) }) == .some(nil),
              let g = m.plugins.first(where: { $0.name == "gamma" }), g.git, m.isOn(g), !PluginInstaller.exists(clone), registry.command("theme.gamma.g") != nil else { return "install" }
        let again = PluginInstaller.incoming(in: m.folder)
        guard PluginInstaller.clone(src.path, to: again) == nil, PluginInstaller.place(again, name: "gamma", in: m.folder, replace: false) != nil else { return "installed a name twice" }
        try? fm.removeItem(at: again)
        write(src, "plugin.json", #"{"name":"gamma","title":"Gamma","version":"1.1.0","permissions":["terminal:run"]}"#)
        write(src, "commands.json", #"[{"id":"hi","run":"echo hi"}]"#)
        guard commit("two") else { return "second commit" }
        guard case .success(let r?) = wait({ await m.prepareUpdate(g) }), r.plugin.manifest?.version == "1.1.0", r.plugin.commands.count == 1,
              r.existing?.manifest?.permissions == [], g.manifest?.version == "1.0.0" else { return "fetching the update" }
        guard wait({ await m.confirm(r, allow: false, replace: false) }) == .some(nil), let g2 = m.plugins.first(where: { $0.name == "gamma" }),
              g2.manifest?.version == "1.1.0", g2.commands.count == 1, m.allowed(g2).isEmpty else { return "updating" }
        guard case .success(nil) = wait({ await m.prepareUpdate(g2) }) else { return "not up to date after the update" }
        guard m.remove(g2, discard: deleter) == nil, !fm.fileExists(atPath: g2.folder.path), m.state[g2.id] == nil else { return "removing gamma" }
        return nil
    }
}
