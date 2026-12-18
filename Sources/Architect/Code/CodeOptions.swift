import Foundation

/// The editor settings, as Monaco takes them (`arch.options` in index.html). Pure, so the self-test can check the mapping.
struct EditorSettings: Equatable {
    var fontFamily = "", fontSize = 12.5, lineHeight = 1.6, ligatures = false
    var tabSize = 4, insertSpaces = true, detectIndentation = true
    var wordWrap = false, minimap = true, lineNumbers = "on", stickyScroll = true, renderWhitespace = "selection"

    static let defaultFont = "ui-monospace, Menlo, monospace"

    /// The owner's values, or the project's own where it has set one.
    @MainActor init(project: String?) {
        let p = Preferences.shared
        fontFamily = p[.editorFontFamily, project: project]; fontSize = p[.editorFontSize, project: project]
        lineHeight = p[.editorLineHeight, project: project]; ligatures = p[.editorLigatures, project: project]
        tabSize = p[.editorTabSize, project: project]; insertSpaces = p[.editorInsertSpaces, project: project]
        detectIndentation = p[.editorDetectIndentation, project: project]; wordWrap = p[.editorWordWrap, project: project]
        minimap = p[.editorMinimap, project: project]; lineNumbers = p[.editorLineNumbers, project: project]
        stickyScroll = p[.editorStickyScroll, project: project]; renderWhitespace = p[.editorRenderWhitespace, project: project]
    }
    init() {}

    /// Monaco wants the line height in pixels; the setting is a multiple of the font size.
    var monaco: [String: Any] {
        let family = fontFamily.trimmingCharacters(in: .whitespaces)
        return [
            "fontFamily": family.isEmpty ? Self.defaultFont : family, "fontSize": fontSize, "lineHeight": (fontSize * lineHeight).rounded(),
            "fontLigatures": ligatures, "tabSize": tabSize, "insertSpaces": insertSpaces, "detectIndentation": detectIndentation,
            "wordWrap": wordWrap ? "on" : "off", "minimap": minimap, "lineNumbers": lineNumbers, "stickyScroll": stickyScroll,
            "renderWhitespace": renderWhitespace,
        ]
    }
}

/// What saving does to the text first: one edit per line, in Monaco's columns (1-based, UTF-16), so the editor applies
/// them as a single undoable step and the cursor stays where it was.
enum Tidy {
    struct Edit: Equatable { var line: Int, from: Int, to: Int, text: String }

    static func edits(_ text: String, trim: Bool, newline: Bool) -> [Edit] {
        guard trim || newline else { return [] }
        let u = Array(text.utf16)
        let eol = text.contains("\r\n") ? "\r\n" : "\n"
        var out: [Edit] = []
        var start = 0, line = 1
        while start <= u.count {
            let nl = u[start...].firstIndex(of: 0x0A)
            var end = nl ?? u.count
            if end > start, u[end - 1] == 0x0D, nl != nil { end -= 1 }  // the CR of a CRLF is not part of the line
            let last = nl == nil
            var kept = end
            if trim { while kept > start, u[kept - 1] == 0x20 || u[kept - 1] == 0x09 { kept -= 1 } }
            let add = last && newline && kept > start  // the last line has text and no line break after it
            if kept < end || add { out.append(Edit(line: line, from: kept - start + 1, to: end - start + 1, text: add ? eol : "")) }
            guard let nl else { break }
            start = nl + 1; line += 1
        }
        return out
    }
}

/// Which tabs may be saved without asking.
enum Autosave {
    /// `failed`: its last save did not work. `conflict`: the bar about a changed file is showing.
    static func allows(mode: String, path: String, dirty: Bool, untitled: Bool, conflict: Bool, failed: Bool) -> Bool {
        mode != "off" && dirty && !untitled && !conflict && !failed
    }
}
