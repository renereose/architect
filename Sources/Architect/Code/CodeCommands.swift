import AppKit

/// Every action of the Code tab as a command in `CommandRegistry` (palette, shortcut editor), and the keys that run them.
extension CodeModel {
    /// Id, title and default shortcut. Commit keeps its ⌘Return on the commit box itself: that key means other things on other tabs.
    nonisolated static let commandTable: [(id: String, title: String, keys: String?)] = [
        ("code.searchInFiles", "Search in Files", "shift+cmd+f"), ("code.goToLine", "Go to Line", "ctrl+g"),
        ("code.showChanges", "Show Changes", "ctrl+shift+g"), ("code.showFiles", "Show Files", "shift+cmd+e"),
        ("code.stageFile", "Stage File", nil), ("code.unstageFile", "Unstage File", nil), ("code.revertFile", "Revert File", nil),
        ("code.stageAll", "Stage All", nil), ("code.unstageAll", "Unstage All", nil), ("code.commit", "Commit", nil),
        ("code.nextChange", "Next Change", "f7"), ("code.previousChange", "Previous Change", "shift+f7"),
        ("code.toggleInlineDiff", "Toggle Inline Diff", nil), ("code.compareWithHead", "Compare with HEAD", nil),
        ("code.revertToHead", "Revert File to HEAD", nil),
        ("code.toggleWordWrap", "Toggle Word Wrap", "alt+z"), ("code.toggleMinimap", "Toggle Minimap", nil),
        ("code.fontIncrease", "Increase Editor Font Size", "cmd+="), ("code.fontDecrease", "Decrease Editor Font Size", "cmd+-"),
        ("code.fontReset", "Reset Editor Font Size", "cmd+0"),
        ("code.closeOthers", "Close Other Tabs", nil), ("code.closeAll", "Close All Tabs", nil), ("code.keepPreview", "Keep Preview Tab", nil),
    ]

    private var root: String? { currentRoot }
    private var active: String? { root.flatMap { state($0).active } }
    private var picked: Change? { changes.open ? changes.list.all.first { $0.id == changes.picked && $0.group != .branch } : nil }
    private func relative(_ path: String) -> String { relativePath(path, in: root ?? "") }

    /// What each command does and when it can. All of them need the Code tab on screen.
    private func behavior(_ id: String) -> (enabled: () -> Bool, run: () -> Void) {
        let onCode = { self.root != nil }
        let file = { self.active != nil }
        let diffOpen = { self.changes.shown != nil }
        switch id {
        case "code.searchInFiles": return (onCode, { self.showSearch() })
        case "code.goToLine": return (file, { self.gotoLine = true })
        case "code.showChanges": return (onCode, { self.changes.showPanel() })
        case "code.showFiles": return (onCode, {
            self.searching = false
            self.changes.open = false
            UserDefaults.standard.set(true, forKey: "codeTree")
        })
        case "code.stageFile": return ({ onCode() && (self.picked != nil || file()) }, {
            if let c = self.picked { self.changes.stage([c]) } else if let a = self.active, let r = self.root { self.changes.stage(paths: [self.relative(a)], in: r) }
        })
        case "code.unstageFile": return ({ onCode() && (self.picked != nil || file()) }, {
            if let c = self.picked { self.changes.unstage([c]) } else if let a = self.active, let r = self.root { self.changes.unstage(paths: [self.relative(a)], in: r) }
        })
        case "code.revertFile": return ({ self.picked != nil }, { if let c = self.picked, let r = self.root { self.confirmRevert(c, root: r) } })
        case "code.stageAll": return ({ onCode() && self.changes.open && !self.changes.readOnly && !(self.changes.list.unstaged + self.changes.list.untracked).isEmpty },
                                      { self.changes.stage(self.changes.list.unstaged + self.changes.list.untracked) })
        case "code.unstageAll": return ({ onCode() && self.changes.open && !self.changes.readOnly && !self.changes.list.staged.isEmpty },
                                        { self.changes.unstage(self.changes.list.staged) })
        case "code.commit": return ({ onCode() && self.changes.open && self.changes.canCommit }, { self.changes.commitAsking() })
        case "code.nextChange": return (diffOpen, { self.changes.step(1) })
        case "code.previousChange": return (diffOpen, { self.changes.step(-1) })
        case "code.toggleInlineDiff": return (diffOpen, { self.changes.setInline(!self.changes.inline) })
        case "code.compareWithHead": return ({ file() && self.diffing == nil && self.changes.shown == nil }, {
            if let a = self.active, let r = self.root { Task { if let why = await self.compareWithHead(a, in: r) { Self.tell(why) } } }
        })
        case "code.revertToHead": return ({ self.active.flatMap { a in self.root.map { self.marks[$0]?.files[self.relative(a)] == .modified } } == true },
                                          { if let a = self.active, let r = self.root { self.askRevertToHead(a, in: r) } })
        case "code.toggleWordWrap": return (onCode, { self.change(.editorWordWrap) { !$0 } })
        case "code.toggleMinimap": return (onCode, { self.change(.editorMinimap) { !$0 } })
        case "code.fontIncrease": return (onCode, { self.change(.editorFontSize) { min($0 + 1, 72) } })
        case "code.fontDecrease": return (onCode, { self.change(.editorFontSize) { max($0 - 1, 6) } })
        case "code.fontReset": return (onCode, { self.change(.editorFontSize) { _ in Setting.editorFontSize.fallback } })
        case "code.closeOthers": return ({ (self.root.map { self.state($0).open.count } ?? 0) > 1 }, {
            if let r = self.root, let a = self.active { for p in self.state(r).open where p != a { self.close(p, in: r) } }
        })
        case "code.closeAll": return ({ !(self.root.map { self.state($0).open.isEmpty } ?? true) }, {
            if let r = self.root { for p in self.state(r).open { self.close(p, in: r) } }
        })
        default: return ({ self.root.map { self.state($0).preview != nil } ?? false }, {  // code.keepPreview
            if let r = self.root, let p = self.state(r).preview { self.keep(p, in: r) }
        })
        }
    }

    func registerCommands(in registry: CommandRegistry? = nil) {
        let registry = registry ?? .shared
        registry.replace(source: "code", with: Self.commandTable.map { row in
            let b = behavior(row.id)
            return Command(id: row.id, title: { row.title }, group: "Code", shortcut: row.keys.flatMap { Shortcut($0) }, enabled: b.enabled, run: b.run)
        })
    }

    /// A setting changed from the editor (zoom, word wrap): the project's own value if it has one, else the owner's.
    private func change<V>(_ key: SettingKey<V>, _ new: (V) -> V) {
        let p = Preferences.shared
        p.set(key, new(p[key, project: root]), project: p.isSet(key.key, project: root) ? root : nil)
    }

    // MARK: keys

    /// The app's own key handling for the commands above, ahead of Monaco and of whatever view has the focus: one
    /// place, so a key never runs twice and the editor never swallows one. A key is taken only when its command is enabled.
    func installKeys() {
        guard keyMonitor == nil else { return }
        let registry = CommandRegistry.shared
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            nonisolated(unsafe) let e = event
            return MainActor.assumeIsolated { self?.take(e, registry) == true ? nil : e }
        }
    }

    private func take(_ event: NSEvent, _ registry: CommandRegistry) -> Bool {
        guard currentRoot != nil, !registry.paletteOpen, let window = event.window, window.isKeyWindow, !(window is NSPanel), window.attachedSheet == nil,
              let pressed = Self.shortcut(of: event) else { return false }
        // In a text field, Option plus a letter types a letter.
        if window.firstResponder is NSText, !pressed.command, !pressed.control, Shortcut.name(of: pressed.key) == nil { return false }
        guard let c = registry.commands.first(where: { $0.source == "code" && registry.shortcut(for: $0) == pressed && $0.enabled() }) else { return false }
        if !event.isARepeat { registry.run(c) }
        return true
    }

    /// The key combination of an event, as a `Shortcut`. ⌘+ is ⇧⌘= on the keyboard: Shift is not part of the "=" key.
    static func shortcut(of event: NSEvent) -> Shortcut? {
        guard var key = event.charactersIgnoringModifiers?.lowercased().first else { return nil }
        let f = event.modifierFlags
        if key == "+" { key = "=" }
        var words: [String] = []
        if f.contains(.control) { words.append("ctrl") }
        if f.contains(.option) { words.append("alt") }
        if f.contains(.shift), key != "=" { words.append("shift") }
        if f.contains(.command) { words.append("cmd") }
        return Shortcut((words + [Shortcut.name(of: key) ?? String(key)]).joined(separator: "+"))
    }

    // MARK: questions

    /// The change is lost, so the file is named and asked about first.
    func confirmRevert(_ c: Change, root: String) {
        let alert = NSAlert()
        if c.group == .untracked {
            alert.messageText = "Move \u{201C}\(c.path)\u{201D} to the Trash?"
            alert.informativeText = "Git does not know this file, so it can only be put back from the Trash."
            alert.addButton(withTitle: "Move to Trash")
        } else {
            alert.messageText = "Revert \u{201C}\(c.path)\u{201D}?"
            alert.informativeText = "Its changes are lost. It goes back to what is staged" + (dirty.contains(root + "/" + c.path) ? ", and edits not yet saved in the editor are dropped too." : ".")
            alert.addButton(withTitle: "Revert")
        }
        alert.addButton(withTitle: "Cancel")
        alert.buttons[0].hasDestructiveAction = true
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        changes.discard(c)
    }

    func askRevertToHead(_ path: String, in root: String) {
        let name = (path as NSString).lastPathComponent
        let alert = NSAlert()
        alert.messageText = "Revert \u{201C}\(name)\u{201D} to HEAD?"
        alert.informativeText = "Every change to it since the last commit is lost" + (dirty.contains(path) ? ", unsaved ones too (\u{2318}Z in the editor brings those back)." : ".")
        alert.addButton(withTitle: "Revert")
        alert.addButton(withTitle: "Cancel")
        alert.buttons[0].hasDestructiveAction = true
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        Task { if let why = await revertToHead(path, in: root) { Self.tell(why) } }
    }

    static func tell(_ why: String) {
        let alert = NSAlert()
        alert.messageText = why
        alert.runModal()
    }
}

extension CodeChangesModel {
    /// What the Commit button needs: something to commit, a message, and nothing running.
    var canCommit: Bool { !readOnly && list.fileCount > 0 && !busy && !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    func commitAsking() {
        commit { n in
            let alert = NSAlert()
            alert.messageText = "Commit all \(n) changed \(n == 1 ? "file" : "files")?"
            alert.informativeText = "Nothing is staged, so every change and every new file is staged first."
            alert.addButton(withTitle: "Commit All")
            alert.addButton(withTitle: "Cancel")
            return alert.runModal() == .alertFirstButtonReturn
        }
    }
}
