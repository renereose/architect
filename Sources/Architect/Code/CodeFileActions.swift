import AppKit

/// The questions behind New File, New Folder, Rename and Move to Trash. Same keys as VS Code: ⌘N, and Return and ⌘⌫
/// in the file tree.
extension CodeModel {
    /// ⌘N: an untitled tab. Saving it asks for the name, starting in the folder that is selected in the tree.
    func newUntitled(in root: String) {
        let folder = startFolder(state(root).selected, in: root)
        addUntitled(in: folder.isEmpty ? root : root + "/" + folder.dropLast(), root: root)
        Task { try? await Task.sleep(for: .milliseconds(200)); editor.focus() }  // from another tab the editor is only about to appear
    }

    /// Asks for a path inside the project, starting in `dir` or else where the tree's selection is. True when it was created.
    @discardableResult
    func askNew(folder: Bool = false, in root: String, at dir: String? = nil) -> Bool {
        let made = ask(folder ? "New folder" : "New file", "Where in \((root as NSString).lastPathComponent)? Folders that don't exist yet are created too.",
                       button: "Create", text: startFolder(dir ?? state(root).selected, in: root)) { self.create($0, folder: folder, in: root) }
        if made, !folder {  // from another tab the editor is only about to appear
            Task { try? await Task.sleep(for: .milliseconds(200)); editor.focus() }
        }
        return made
    }

    func askRename(_ path: String, in root: String) {
        let name = (path as NSString).lastPathComponent, dir = (path as NSString).deletingLastPathComponent
        // The part before the extension is selected, as in Finder.
        ask("Rename \u{201C}\(name)\u{201D}", "", button: "Rename", text: name, select: (name as NSString).deletingPathExtension) {
            if $0.contains("/") { return "A name can't contain a slash." }
            return CodeFiles.problem($0) ?? self.rename(path, to: dir + "/" + $0, in: root)
        }
    }

    /// Where an untitled tab goes on another computer, whose folders the Mac's own panel can't show.
    func askPath(_ path: String, in root: String) -> URL? {
        var chosen: URL?
        ask("Save as", "Where in \((root as NSString).lastPathComponent)?", button: "Save", text: relativePath(path, in: root)) {
            if let why = CodeFiles.problem($0) { return why }
            let to = root + "/" + $0
            if CodeFiles.isFolder(to) != nil { return "\u{201C}\($0)\u{201D} already exists." }
            chosen = URL(fileURLWithPath: to)
            return nil
        }
        return chosen
    }

    func askTrash(_ path: String, in root: String) {
        let n = unsaved(at: path), alert = NSAlert()
        alert.messageText = "Move \u{201C}\((path as NSString).lastPathComponent)\u{201D} to the \(Far.at(path) == nil ? "Trash" : "computer's Recycle Bin")?"
        alert.informativeText = "You can put it back from there." + (n == 0 ? "" : " Unsaved changes in \(n == 1 ? "1 file" : "\(n) files") are lost.")
        alert.addButton(withTitle: "Move to Trash")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        do { try trash(path, in: root) } catch { NSAlert(error: error).runModal() }
    }

    /// "src/app/" for a folder, or for a file in it. Empty at the top of the project.
    private func startFolder(_ path: String?, in root: String) -> String {
        guard let path else { return "" }
        let dir = CodeFiles.isFolder(path) == true ? path : (path as NSString).deletingLastPathComponent
        return dir.hasPrefix(root + "/") ? relativePath(dir, in: root) + "/" : ""
    }

    /// Asks for a text until `attempt` has nothing to say against it. False when cancelled. The cursor starts at the end,
    /// or with `select` selected.
    @discardableResult
    private func ask(_ title: String, _ info: String, button: String, text: String, select: String = "", _ attempt: (String) -> String?) -> Bool {
        let alert = NSAlert(), field = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        alert.messageText = title
        alert.informativeText = info
        alert.addButton(withTitle: button)
        alert.addButton(withTitle: "Cancel")
        field.stringValue = text
        field.usesSingleLineMode = true
        field.setAccessibilityLabel(title)
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        DispatchQueue.main.async {  // once the alert is up: a field that gets the focus selects everything
            field.currentEditor()?.selectedRange = NSRange(location: select.isEmpty ? text.utf16.count : 0, length: select.utf16.count)
        }
        while alert.runModal() == .alertFirstButtonReturn {
            guard let why = attempt(field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)) else { return true }
            alert.informativeText = why
        }
        return false
    }
}
