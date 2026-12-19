import SwiftUI
import AppKit

/// Every registered command with its shortcut, to filter by name or by pressing the keys. Click a row and press the
/// new keys: Delete removes the shortcut, Escape cancels. A shortcut another command has is only taken after asking.
/// Saved in the `keys` setting, which reaches the menus through `ShortcutOverrides`.
struct KeyboardPane: View {
    private var registry: CommandRegistry { .shared }
    @State private var query = ""
    /// The combination pressed in "Press keys to find".
    @State private var found: Shortcut?
    /// The command id being recorded, or `Self.finding`.
    @State private var recording: String?
    @State private var held: NSEvent.ModifierFlags = []
    @State private var notice: Notice?
    @State private var monitor: Any?
    @State private var resettingAll = false

    /// A line under one command's row: why a key could not be used, or a conflict to settle.
    private struct Notice { let id: String; let text: String; var take: Shortcut? = nil }
    private static let finding = " find"

    var body: some View {
        let overrides = Preferences.shared[.keys]
        let list = registry.commands.filter { c in
            (query.isEmpty || SettingsSearch.matches(query, c.title(), c.id, c.group ?? "")) && (found == nil || ShortcutEdits.effective(c, overrides) == found)
        }
        VStack(alignment: .leading, spacing: Space.l) {
            HStack(spacing: Space.m) {
                HStack(spacing: Space.s) {
                    Image(systemName: "line.3.horizontal.decrease").font(.ui(.caption)).foregroundStyle(Theme.secondary)
                    TextField("Filter commands", text: $query).textFieldStyle(.plain).font(.ui(.body))
                        .onKeyPress(.escape) { query = ""; return .handled }
                        .accessibilityLabel("Filter commands by name")
                }
                .padding(.horizontal, Space.m).frame(height: Height.control)
                .background(Theme.inset, in: RoundedRectangle(cornerRadius: Radius.m))
                .overlay(RoundedRectangle(cornerRadius: Radius.m).strokeBorder(Theme.line, lineWidth: 1).allowsHitTesting(false))
                findField
                Spacer(minLength: 0)
                Button("Reset All") { resettingAll = true }.buttonStyle(ArchButton()).disabled(overrides.isEmpty)
                    .confirmationDialog("Reset every shortcut?", isPresented: $resettingAll) {
                        Button("Reset All", role: .destructive) { Preferences.shared[.keys] = [:]; notice = nil }
                    } message: { Text("Every command gets its own shortcut back.") }
            }
            if list.isEmpty {
                Text(found.map { s in ShortcutEdits.reserved[s.text].map { "\(s.display) is \($0), which macOS keeps." } ?? "No command uses \(s.display)." }
                     ?? "No command matches “\(query)”.")
                    .font(.ui(.body)).foregroundStyle(Theme.secondary).padding(.vertical, Space.m)
            }
            ForEach(groups(list), id: \.title) { group in
                VStack(alignment: .leading, spacing: Space.s) {
                    Text(group.title).font(.ui(.caption, .semibold)).foregroundStyle(Theme.secondary)
                    VStack(spacing: 0) {
                        ForEach(Array(group.commands.enumerated()), id: \.element.id) { i, c in
                            if i > 0 { Rectangle().fill(Theme.line).frame(height: 1).padding(.leading, Space.l) }
                            row(c, overrides)
                        }
                    }
                    .background(Theme.card, in: RoundedRectangle(cornerRadius: Radius.l))
                    .overlay(RoundedRectangle(cornerRadius: Radius.l).strokeBorder(Theme.line, lineWidth: 1).allowsHitTesting(false))
                }
            }
            Text("Click a command and press its new keys. Delete removes the shortcut, Escape cancels.")
                .font(.ui(.caption)).foregroundStyle(Theme.secondary)
        }
        .onDisappear(perform: stop)
    }

    private var findField: some View {
        HStack(spacing: Space.s) {
            Image(systemName: "keyboard").font(.ui(.caption)).foregroundStyle(recording == Self.finding ? Theme.accent : Theme.secondary)
            if let found {
                Text(found.display).font(.ui(.body, .medium)).foregroundStyle(Theme.primary)
                Button { self.found = nil } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.secondary) }
                    .buttonStyle(IconStyle()).accessibilityLabel("Clear the keys")
            } else {
                Text(recording == Self.finding ? (ShortcutEdits.symbols(held) + "…") : "Press keys to find")
                    .font(.ui(.body)).foregroundStyle(recording == Self.finding ? Theme.primary : Theme.secondary)
            }
        }
        .padding(.horizontal, Space.m).frame(height: Height.control)
        .background(Theme.inset, in: RoundedRectangle(cornerRadius: Radius.m))
        .overlay(RoundedRectangle(cornerRadius: Radius.m).strokeBorder(recording == Self.finding ? Theme.accent : Theme.line, lineWidth: 1).allowsHitTesting(false))
        .contentShape(Rectangle())
        .keyRow { recording == Self.finding ? stop() : record(Self.finding) }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(found.map { "Showing the command of \($0.display)" } ?? "Press keys to find their command")
        .accessibilityAction { record(Self.finding) }
    }

    private func row(_ c: Command, _ overrides: [String: String]) -> some View {
        let s = ShortcutEdits.effective(c, overrides), changed = overrides[c.id] != nil, on = recording == c.id
        return VStack(alignment: .leading, spacing: Space.s) {
            HStack(spacing: Space.m) {
                Text(c.title()).font(.ui(.large)).foregroundStyle(Theme.primary).lineLimit(1)
                if changed { Circle().fill(Theme.accent).frame(width: 6, height: 6).accessibilityLabel("Changed") }
                Spacer(minLength: 8)
                Button { on ? stop() : record(c.id) } label: {
                    Text(on ? (held.isEmpty ? "Press keys…" : ShortcutEdits.symbols(held) + "…") : s?.display ?? "None")
                        .font(.ui(.body, s == nil && !on ? .regular : .medium))
                        .foregroundStyle(on ? Theme.accent : s == nil ? Theme.secondary : Theme.primary)
                        .padding(.horizontal, Space.m).frame(minWidth: 72, minHeight: Height.small)
                        .background(on ? Theme.accent.opacity(0.12) : Theme.inset, in: RoundedRectangle(cornerRadius: Radius.m))
                        .overlay(RoundedRectangle(cornerRadius: Radius.m).strokeBorder(on ? Theme.accent : Theme.line, lineWidth: 1))
                }
                .buttonStyle(TileStyle())
                .accessibilityLabel("\(c.title()), shortcut \(s?.display ?? "none")")
                .accessibilityHint("Records a new shortcut")
                Group {
                    if changed {
                        Button("Reset") { put(c.shortcut, for: c.id, taking: false) }
                            .buttonStyle(LinkStyle()).font(.ui(.caption, .medium))
                            .help(c.shortcut.map { "Back to \($0.display)" } ?? "Back to no shortcut")
                            .accessibilityLabel("Reset the shortcut of \(c.title())")
                    } else {
                        Color.clear.frame(height: 1)  // keeps the column, without growing the row
                    }
                }
                .frame(width: 38, alignment: .trailing)
            }
            if let notice, notice.id == c.id {
                HStack(spacing: Space.m) {
                    Label(notice.text, systemImage: "exclamationmark.triangle.fill").font(.ui(.caption)).foregroundStyle(Theme.error)
                    Spacer(minLength: 0)
                    if let take = notice.take {
                        Button("Use \(take.display) Here") { put(take, for: c.id, taking: true) }.buttonStyle(ArchButton(primary: true))
                        Button("Cancel") { self.notice = nil }.buttonStyle(ArchButton())
                    }
                }
            }
        }
        .padding(.horizontal, Space.l).padding(.vertical, Space.m)
        .contentShape(Rectangle())
        .keyRow { on ? stop() : record(c.id) }
        .help(c.id)
    }

    private func groups(_ list: [Command]) -> [(title: String, commands: [Command])] {
        var out: [(title: String, commands: [Command])] = []
        for c in list {
            let title = c.group ?? Setting.words(String(c.id.prefix { $0 != "." }))
            if let i = out.firstIndex(where: { $0.title == title }) { out[i].commands.append(c) } else { out.append((title, [c])) }
        }
        return out
    }

    // MARK: Recording

    private func record(_ target: String) {
        stop()
        recording = target
        ShortcutOverrides.recording = true
        held = []
        if notice?.id != target { notice = nil }
        let bare = target == Self.finding || registry.command(target)?.allowsBareKey == true
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { event in
            let press = Press(modifiersOnly: event.type == .flagsChanged, code: event.keyCode, shortcut: event.type == .keyDown ? ShortcutEdits.shortcut(event, allowingBare: bare) : nil,
                              held: event.modifierFlags.intersection([.command, .option, .control, .shift]))
            return MainActor.assumeIsolated { pressed(press) } ? nil : event
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recording = nil
        ShortcutOverrides.recording = false
        held = []
    }

    /// What the recorder needs of a key event.
    private struct Press { let modifiersOnly: Bool; let code: UInt16; let shortcut: Shortcut?; let held: NSEvent.ModifierFlags }

    /// Takes every key press while recording, so a shortcut being recorded does not also run its command.
    /// Returns whether the press was taken.
    private func pressed(_ press: Press) -> Bool {
        guard let target = recording else { return false }
        if press.modifiersOnly {
            held = press.held
            return false
        }
        if press.code == 53 { stop(); return true }  // Escape
        if press.code == 51 || press.code == 117, target != Self.finding {  // Delete, Forward Delete
            stop()
            put(nil, for: target, taking: false)
            return true
        }
        guard let s = press.shortcut else {
            let bare = target == Self.finding || registry.command(target)?.allowsBareKey == true
            notice = Notice(id: target, text: (bare ? "Use a letter, a digit or a sign." : "Use ⌘, ⌥ or ⌃ with a letter, a digit or a sign.") + " Escape cancels.")
            return true
        }
        stop()
        if target == Self.finding {
            found = s
        } else if let what = ShortcutEdits.reserved[s.text] {
            notice = Notice(id: target, text: "\(s.display) is \(what), which macOS keeps.")
        } else {
            put(s, for: target, taking: false)
        }
        return true
    }

    /// Saves a shortcut for a command, or asks first when another command has it.
    private func put(_ s: Shortcut?, for id: String, taking: Bool) {
        let prefs = Preferences.shared, overrides = prefs[.keys]
        if !taking, let s, let other = ShortcutEdits.conflict(s, for: id, in: registry.commands, overrides: overrides) {
            notice = Notice(id: id, text: "\(s.display) is the shortcut of \(other.title()).", take: s)
            return
        }
        prefs[.keys] = ShortcutEdits.assign(s, to: id, in: registry.commands, overrides: overrides, taking: taking)
        notice = nil
    }
}
