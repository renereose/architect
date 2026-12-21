import Foundation

extension Check {
    static func settingsSchema(_ home: String) -> String? {
        let fm = FileManager.default, file = URL(fileURLWithPath: home + "/schema-settings.json")
        func onDisk() -> [String: Any] { (try? JSONSerialization.jsonObject(with: Data(contentsOf: file))) as? [String: Any] ?? [:] }
        func put(_ json: String) { try? Data(json.utf8).write(to: file, options: .atomic) }
        // The run loop may return at once when it has nothing but the main queue, so the time is slept, too.
        func spin(_ done: () -> Bool) -> Bool {
            for _ in 0..<60 where !done() { autoreleasepool { _ = RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.05)) }; usleep(50_000) }
            return done()
        }

        // the declarations
        let p = Preferences(file: file), keys = p.declarations.map(\.key)
        guard Set(keys).count == keys.count, keys.count == Setting.builtIn.count else { return "two settings share a key" }
        for s in p.declarations {
            if case .failure(let e) = s.check(s.defaultValue.json) { return "the default of \(s.key) \(e.reason)" }
            guard s.kind != .choice || s.options.count == s.optionTitles.count else { return "\(s.key) names a choice twice or not at all" }
        }
        guard p.sections == ["general", "appearance", "terminal", "editor", "notifications", "browser", "storage", "keys"],
              p.declarations(in: "keys").map(\.key) == ["keys"] else { return "sections: \(p.sections)" }
        guard Setting.words("onFocusChange") == "On focus change", Setting.generalStartupTab.options[1] == "overview", Setting.generalStartupTab.optionTitles[1] == "Overview" else { return "option titles" }

        // defaults, a user value, only changes written
        guard p[.terminalFontSize] == 12, p[.editorTabSize] == 4, p[.terminalCursorShape] == "block", p[.terminalShellArgs] == ["-l"],
              p[.keys].isEmpty, p[.editorMinimap], p.value("editor.fontSize") == .double(12.5), p.value("nope") == nil, p.problems.isEmpty else { return "defaults" }
        p[.terminalFontSize] = 14
        p[.editorMinimap] = false
        p[.keys] = ["code.save": "cmd+s"]
        p[.editorTabSize] = 99  // refused
        guard p[.terminalFontSize] == 14, !p[.editorMinimap], p[.editorTabSize] == 4, p.set(.editorTabSize, 99) != nil, p.set("x.y", .bool(true)) != nil else { return "setting a value" }
        p[.editorMinimap] = true
        p.set("terminal.fontSize", .int(15))  // a whole number is a good Double
        var disk = onDisk()
        guard disk["terminal.fontSize"] as? Double == 15, disk["editor.minimap"] == nil, disk["editor.tabSize"] == nil,
              (disk["keys"] as? [String: String]) == ["code.save": "cmd+s"], disk["theme"] as? String == Palette.architectDark.id,
              disk["connectClaude"] as? Bool == true else { return "written: \(disk)" }
        let again = Preferences(file: file)
        guard again[.terminalFontSize] == 15, again[.keys]["code.save"] == "cmd+s", again.isSet("terminal.fontSize"), !again.isSet("editor.minimap") else { return "did not survive a restart" }
        p.set(.terminalFontSize, nil)
        guard onDisk()["terminal.fontSize"] == nil, p[.terminalFontSize] == 12 else { return "back to the default is still written" }

        // unknown keys, wrong types and values out of range
        put(#"{"theme":"monokai-pro","plugin.zoom":2,"zzz":{"a":[1]},"terminal.fontSize":"big","editor.tabSize":99,"editor.minimap":1,"terminal.cursorShape":"bar","terminal.shellArgs":["-l",3],"terminal.env":{"A":"1"},"editor.autosave":"later"}"#)
        let r = Preferences(file: file)
        guard r[.terminalFontSize] == 12, r[.editorTabSize] == 4, r[.editorMinimap], r[.terminalShellArgs] == ["-l"], r[.editorAutosave] == "off" else { return "a bad value was used" }
        guard r[.terminalCursorShape] == "bar", r[.terminalEnv] == ["A": "1"], r.current == .monokaiPro else { return "good values next to bad ones were lost" }
        let reported = Dictionary(uniqueKeysWithValues: r.problems.map { ($0.key, $0.reason) })
        guard Set(reported.keys) == ["terminal.fontSize", "editor.tabSize", "editor.minimap", "terminal.shellArgs", "editor.autosave"],
              reported["editor.tabSize"] == "must be from 1 to 16", reported["editor.minimap"] == "must be true or false" else { return "problems: \(reported)" }
        r[.editorLigatures] = true
        disk = onDisk()
        guard disk["plugin.zoom"] as? Int == 2, (disk["zzz"] as? [String: [Int]]) == ["a": [1]], disk["terminal.fontSize"] as? String == "big",
              disk["editor.ligatures"] as? Bool == true else { return "unknown or bad keys were dropped: \(disk)" }

        // a setting declared at run time picks up its value
        let zoom = Setting.double("plugin.zoom", 1, "Zoom", "A plugin's.", in: 0.5...3)
        guard r.declare(zoom) == nil, r[zoom] == 2, r.sections.last == "plugin", r.declare(Setting.bool("plugin.zoom", true, "", "")) != nil,
              r.declare(Setting.int("plugin.bad", 9, "", "", in: 0...1)) != nil, r.declare(Setting.bool("theme", true, "", "")) != nil else { return "declaring at run time" }

        // project overrides
        let proj = home + "/schema-project"
        guard r.set(.terminalFontSize, 18, project: proj) == nil, r[.terminalFontSize, project: proj] == 18, r[.terminalFontSize] == 12 else { return "an override did not win" }
        r[.terminalFontSize] = 13
        guard r[.terminalFontSize, project: proj] == 18, r[.editorTabSize, project: proj] == 4, r[.terminalFontSize, project: nil] == 13 else { return "an override and the owner's value mixed" }
        r.set(.terminalFontSize, nil, project: proj)
        guard r[.terminalFontSize, project: proj] == 13, !fm.fileExists(atPath: Preferences.overridesFile(proj).path) else { return "removing an override" }
        try? Data(#"{"editor.tabSize":8,"terminal.fontSize":500,"mine":true}"#.utf8).write(to: Preferences.overridesFile(proj))
        guard r[.editorTabSize, project: proj] == 8, r[.terminalFontSize, project: proj] == 13, r.problems(project: proj).map(\.key) == ["terminal.fontSize"] else { return "a hand-written project file" }
        r.set(.editorTabSize, 2, project: proj)
        let projDisk = (try? JSONSerialization.jsonObject(with: Data(contentsOf: Preferences.overridesFile(proj)))) as? [String: Any] ?? [:]
        guard r.value("editor.tabSize", project: proj) == .int(2), projDisk["mine"] as? Bool == true, projDisk["terminal.fontSize"] as? Int == 500 else { return "an override write lost keys" }
        try? Data("{oops".utf8).write(to: Preferences.overridesFile(proj))
        guard r[.editorTabSize, project: proj] == 4, r.problems(project: proj).count == 1, r.set(.editorTabSize, 3, project: proj) != nil,
              (try? String(contentsOf: Preferences.overridesFile(proj), encoding: .utf8)) == "{oops" else { return "a broken project file" }

        // a hand edit: read directly, then through the watch, replaced as editors do and written in place
        put(#"{"terminal.fontSize":20}"#)
        r.reload()
        guard r[.terminalFontSize] == 20, r.problems.isEmpty, !r[.editorLigatures], r.current == .architectDark else { return "reload" }
        // a view that read a setting is drawn again when one changes, here, in a project or by hand
        nonisolated(unsafe) var redraws = 0  // told on this thread, by the change itself
        func watch(_ read: @escaping () -> Void) { withObservationTracking(read) { redraws += 1 } }
        watch { _ = r[.editorTabSize] }
        r[.editorLineHeight] = 1.1
        guard String(decoding: (try? Data(contentsOf: file)) ?? Data(), as: UTF8.self).contains("\"editor.lineHeight\" : 1.1,\n") else { return "1.1 is not written as 1.1" }
        try? fm.removeItem(at: Preferences.overridesFile(proj))
        watch { _ = r[.editorTabSize, project: proj] }
        r.set(.terminalFontSize, 30, project: proj)
        watch { _ = r[.terminalFontSize] }
        r.reload()
        guard redraws == 2 else { return "a reload of an unchanged file redrew" }
        put(#"{"terminal.fontSize":20}"#)
        r.reload()
        guard redraws == 3 else { return "views were not told: \(redraws) of 3" }
        put(#"{"terminal.fontSize":21}"#)
        guard spin({ r[.terminalFontSize] == 21 }) else { return "the watch missed a replaced file" }
        guard let h = FileHandle(forWritingAtPath: file.path) else { return "no file" }
        h.truncateFile(atOffset: 0); h.write(Data(#"{"terminal.fontSize":22.5}"#.utf8)); h.closeFile()
        guard spin({ r[.terminalFontSize] == 22.5 }) else { return "the watch missed a write in place" }
        // the app's own save does not come back as a change
        r[.terminalFontSize] = 23
        let saved = onDisk()
        _ = spin { false }
        guard r[.terminalFontSize] == 23, NSDictionary(dictionary: onDisk()) == NSDictionary(dictionary: saved) else { return "an own save came back" }
        // broken while running: the last good values stay, and the edit is kept aside before the next save
        put("{half")
        guard spin({ !r.problems.isEmpty }), r[.terminalFontSize] == 23 else { return "a broken hand edit was applied" }
        r[.editorTabSize] = 3
        guard (try? String(contentsOf: file.appendingPathExtension("broken"), encoding: .utf8)) == "{half", onDisk()["editor.tabSize"] as? Int == 3,
              onDisk()["terminal.fontSize"] as? Double == 23 else { return "a broken hand edit was written over" }
        return nil
    }
}
