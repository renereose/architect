import Foundation

/// Self-test of what the editor does with its settings. The web view is not driven here: this is the mapping that feeds it,
/// the decisions around saving, and the commands that carry the Code tab's keys.
extension Check {
    /// Applies `Tidy` edits the way the page does: by line and column, on the text of that line.
    private static func applied(_ edits: [Tidy.Edit], to text: String) -> String {
        var lines = text.components(separatedBy: "\n")
        for e in edits {
            var u = Array(lines[e.line - 1].utf16)
            u.replaceSubrange((e.from - 1)..<(e.to - 1), with: Array(e.text.utf16))
            lines[e.line - 1] = String(decoding: u, as: UTF16.self)
        }
        return lines.joined(separator: "\n")
    }

    static func codeSettings(_ home: String) -> String? {
        var s = EditorSettings()
        s.fontSize = 14; s.lineHeight = 1.5; s.wordWrap = true; s.lineNumbers = "relative"; s.ligatures = true; s.tabSize = 2; s.insertSpaces = false
        let o = s.monaco
        guard o["lineHeight"] as? Double == 21, o["fontSize"] as? Double == 14, o["wordWrap"] as? String == "on", o["lineNumbers"] as? String == "relative",
              o["fontLigatures"] as? Bool == true, o["tabSize"] as? Int == 2, o["insertSpaces"] as? Bool == false else { return "options \(o)" }
        guard o["fontFamily"] as? String == EditorSettings.defaultFont else { return "an empty font family is the default stack" }
        s.fontFamily = " Fira Code, monospace "
        guard s.monaco["fontFamily"] as? String == "Fira Code, monospace" else { return "font family kept" }
        guard EditorSettings().monaco["lineHeight"] as? Double == 20, EditorSettings().monaco["wordWrap"] as? String == "off" else { return "default line height in pixels" }

        for (mode, dirty, untitled, conflict, failed, expect) in [
            ("off", true, false, false, false, false), ("afterDelay", true, false, false, false, true), ("onFocusChange", true, false, false, false, true),
            ("afterDelay", false, false, false, false, false), ("afterDelay", true, true, false, false, false),
            ("onFocusChange", true, false, true, false, false), ("afterDelay", true, false, false, true, false),
        ] where Autosave.allows(mode: mode, path: "/a", dirty: dirty, untitled: untitled, conflict: conflict, failed: failed) != expect {
            return "autosave \(mode) dirty \(dirty) untitled \(untitled) conflict \(conflict) failed \(failed)"
        }

        for (text, trim, nl, want) in [
            ("a  \nb\t\n", true, false, "a\nb\n"), ("a  \nb", false, true, "a  \nb\n"), ("a  \r\nb \r\n", true, true, "a\r\nb\r\n"),
            ("a\r\nb  ", true, true, "a\r\nb\r\n"), ("   ", true, true, ""), ("  \n \t", true, true, "\n"), ("   ", false, true, "   \n"),
            ("", true, true, ""), ("abc\n", true, true, "abc\n"), ("tab\t", true, false, "tab"), ("é  ", true, false, "é"),
        ] {
            let e = Tidy.edits(text, trim: trim, newline: nl)
            guard applied(e, to: text) == want else { return "tidy \(text.debugDescription) trim \(trim) newline \(nl): \(applied(e, to: text).debugDescription)" }
        }
        guard Tidy.edits("a  \nb", trim: false, newline: false).isEmpty, Tidy.edits("clean\n", trim: true, newline: true).isEmpty else { return "tidy without changes has no edits" }

        // The size limit, and one file opened anyway.
        let fm = FileManager.default
        try? fm.createDirectory(atPath: home + "/limits", withIntermediateDirectories: true)
        let dir = (home + "/limits").realPath  // the scan reports paths as the file system spells them
        try? fm.createDirectory(atPath: dir + "/.git", withIntermediateDirectories: true)
        try? fm.createDirectory(atPath: dir + "/src", withIntermediateDirectories: true)
        try? fm.createDirectory(atPath: dir + "/dist", withIntermediateDirectories: true)
        try? fm.createDirectory(atPath: dir + "/node_modules", withIntermediateDirectories: true)
        fm.createFile(atPath: dir + "/big.txt", contents: Data(repeating: 0x61, count: 1_500_000))
        fm.createFile(atPath: dir + "/src/a.txt", contents: Data("a".utf8))
        fm.createFile(atPath: dir + "/dist/b.txt", contents: Data("b".utf8))
        let was = CodeFiles.maxBytes
        defer { CodeFiles.maxBytes = was }
        CodeFiles.maxBytes = 1_000_000
        guard CodeFiles.read(dir + "/big.txt") == .tooLarge, case .text(let t) = CodeFiles.read(dir + "/big.txt", force: true), t.utf8.count == 1_500_000 else { return "size limit, open anyway" }
        CodeFiles.maxBytes = 2_000_000
        guard case .text = CodeFiles.read(dir + "/big.txt") else { return "a raised limit opens the file" }
        guard CodeFiles.sizeText(1_500_000).contains("MB") else { return "size text" }

        // Hidden folders: what the setting lists is not in the tree; the scan always skips .git, node_modules and .build.
        let names = { (h: [String]) in CodeFiles.list(dir, hidden: h).map(\.name) }
        guard names([".git"]) == ["dist", "node_modules", "src", "big.txt"], names([".git", "node_modules"]) == ["dist", "src", "big.txt"],
              names([]).contains(".git") else { return "hidden folders in the listing: \(names([".git"]))" }
        let scan = CodeFiles.candidates(in: dir, hidden: [".git", "dist"]).sorted()
        guard scan == ["big.txt", "src/a.txt"] else { return "hidden folders in the scan: \(scan)" }
        Git.run(["init", "-q"], in: dir)
        let tracked = CodeFiles.candidates(in: dir, hidden: [".git", "dist"]).sorted()
        guard tracked == ["big.txt", "src/a.txt"] else { return "hidden folders in a repository's file list: \(tracked)" }

        // Keys written as words.
        for t in ["f7", "shift+f7", "cmd+return", "ctrl+left", "alt+cmd+space", "cmd+escape", "shift+cmd+delete", "ctrl+tab", "cmd+up", "f12"] {
            guard let k = Shortcut(t), Shortcut(k.text) == k, k.text == t else { return "named key round trip \(t)" }
        }
        for bad in ["return", "left", "shift+return", "f13", "cmd+f0", "space"] where Shortcut(bad) != nil { return "accepted \(bad)" }
        guard Shortcut("f7")?.display == "F7", Shortcut("cmd+return")?.display == "⌘↩", Shortcut("ctrl+left")?.display == "⌃←",
              Shortcut("F7") == Shortcut("f7"), Shortcut("shift+f7") != Shortcut("f7") else { return "named key display" }
        return MainActor.assumeIsolated { codeCommands() }
    }

    @MainActor private static func codeCommands() -> String? {
        let ids = CodeModel.commandTable.map(\.id)
        guard Set(ids).count == ids.count, ids.allSatisfy({ $0.hasPrefix("code.") }) else { return "command ids are not unique" }
        let r = CommandRegistry()
        CodeModel().registerCommands(in: r)
        guard r.commands.map(\.id) == ids else { return "registered \(r.commands.map(\.id))" }
        for c in r.commands where c.enabled() { return "\(c.id) is enabled with no Code tab on screen" }
        let keys = CodeModel.commandTable.compactMap(\.keys)
        guard Set(keys).count == keys.count, keys.allSatisfy({ Shortcut($0) != nil }) else { return "default shortcuts" }
        let want = ["code.searchInFiles": "shift+cmd+f", "code.goToLine": "ctrl+g", "code.showChanges": "ctrl+shift+g", "code.showFiles": "shift+cmd+e",
                    "code.nextChange": "f7", "code.previousChange": "shift+f7", "code.toggleWordWrap": "alt+z", "code.fontReset": "cmd+0"]
        for (id, k) in want where r.command(id).flatMap({ r.shortcut(for: $0) })?.text != Shortcut(k)?.text { return "shortcut of \(id)" }
        return nil
    }
}
