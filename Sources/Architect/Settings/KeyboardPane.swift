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
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "line.3.horizontal.decrease").font(.system(size: 11)).foregroundStyle(Theme.secondary)
                    TextField("Filter commands", text: $query).textFieldStyle(.plain).font(.system(size: 12.5))
                        .onKeyPress(.escape) { query = ""; return .handled }
                        .accessibilityLabel("Filter commands by name")
                }
                .padding(.horizontal, 9).frame(height: 28)
                .background(Theme.inset, in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Theme.line, lineWidth: 1).allowsHitTesting(false))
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
                    .font(.system(size: 12.5)).foregroundStyle(Theme.secondary).padding(.vertical, 8)
            }
            ForEach(groups(list), id: \.title) { group in
                VStack(alignment: .leading, spacing: 6) {
                    Text(group.title).font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.secondary)
                    VStack(spacing: 0) {
                        ForEach(Array(group.commands.enumerated()), id: \.element.id) { i, c in
                            if i > 0 { Rectangle().fill(Theme.line).frame(height: 1).padding(.leading, 14) }
                            row(c, overrides)
                        }
                    }
                    .background(Theme.card, in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.line, lineWidth: 1).allowsHitTesting(false))
                }
            }
            Text("Click a command and press its new keys. Delete removes the shortcut, Escape cancels.")
                .font(.system(size: 11.5)).foregroundStyle(Theme.secondary)
        }
        .onDisappear(perform: stop)
    }

    private var findField: some View {
        HStack(spacing: 6) {
            Image(systemName: "keyboard").font(.system(size: 11)).foregroundStyle(recording == Self.finding ? Theme.accent : Theme.secondary)
            if let found {
                Text(found.display).font(.system(size: 12.5, weight: .medium)).foregroundStyle(Theme.primary)
                Button { self.found = nil } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.secondary) }
                    .buttonStyle(.plain).accessibilityLabel("Clear the keys")
            } else {
                Text(recording == Self.finding ? (ShortcutEdits.symbols(held) + "…") : "Press keys to find")
                    .font(.system(size: 12.5)).foregroundStyle(recording == Self.finding ? Theme.primary : Theme.secondary)
            }
        }
        .padding(.horizontal, 9).frame(height: 28)
        .background(Theme.inset, in: RoundedRectangle(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(recording == Self.finding ? Theme.accent : Theme.line, lineWidth: 1).allowsHitTesting(false))
        .contentShape(Rectangle())
        .onTapGesture { recording == Self.finding ? stop() : record(Self.finding) }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(found.map { "Showing the command of \($0.display)" } ?? "Press keys to find their command")
        .accessibilityAction { record(Self.finding) }
    }

    private func row(_ c: Command, _ overrides: [String: String]) -> some View {
        let s = ShortcutEdits.effective(c, overrides), changed = overrides[c.id] != nil, on = recording == c.id
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(c.title()).font(.system(size: 13)).foregroundStyle(Theme.primary).lineLimit(1)
                if changed { Circle().fill(Theme.accent).frame(width: 6, height: 6).accessibilityLabel("Changed") }
                Spacer(minLength: 8)
                Button { on ? stop() : record(c.id) } label: {
                    Text(on ? (held.isEmpty ? "Press keys…" : ShortcutEdits.symbols(held) + "…") : s?.display ?? "None")
                        .font(.system(size: 12.5, weight: s == nil && !on ? .regular : .medium))
                        .foregroundStyle(on ? Theme.accent : s == nil ? Theme.secondary : Theme.primary)
                        .padding(.horizontal, 8).frame(minWidth: 72, minHeight: 24)
                        .background(on ? Theme.accent.opacity(0.12) : Theme.inset, in: RoundedRectangle(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(on ? Theme.accent : Theme.line, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(c.title()), shortcut \(s?.display ?? "none")")
                .accessibilityHint("Records a new shortcut")
                Group {
                    if changed {
                        Button("Reset") { put(c.shortcut, for: c.id, taking: false) }
                            .buttonStyle(.plain).font(.system(size: 11.5, weight: .medium)).foregroundStyle(Theme.secondary)
                            .help(c.shortcut.map { "Back to \($0.display)" } ?? "Back to no shortcut")
                            .accessibilityLabel("Reset the shortcut of \(c.title())")
                    } else {
                        Color.clear.frame(height: 1)  // keeps the column, without growing the row
                    }
                }
                .frame(width: 38, alignment: .trailing)
            }
            if let notice, notice.id == c.id {
                HStack(spacing: 8) {
                    Label(notice.text, systemImage: "exclamationmark.triangle.fill").font(.system(size: 11.5)).foregroundStyle(Theme.error)
                    Spacer(minLength: 0)
                    if let take = notice.take {
                        Button("Use \(take.display) Here") { put(take, for: c.id, taking: true) }.buttonStyle(ArchButton(primary: true))
                        Button("Cancel") { self.notice = nil }.buttonStyle(ArchButton())
                    }
                }
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .contentShape(Rectangle())
        .onTapGesture { on ? stop() : record(c.id) }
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
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { event in
            let press = Press(modifiersOnly: event.type == .flagsChanged, code: event.keyCode, shortcut: event.type == .keyDown ? ShortcutEdits.shortcut(event) : nil,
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
            notice = Notice(id: target, text: "Use ⌘, ⌥ or ⌃ with a letter, a digit or a sign. Escape cancels.")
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
