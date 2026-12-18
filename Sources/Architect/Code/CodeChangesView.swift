import SwiftUI

/// The Changes panel, in place of the file tree: everything that differs, grouped as Staged, Changes and Untracked, with
/// the commit box under it. Arrows move, Return opens the diff, Space stages or unstages. A click opens the diff too.
struct CodeChangesView: View {
    @EnvironmentObject private var code: CodeModel
    @ObservedObject var changes: CodeChangesModel
    let root: String
    @FocusState private var focused: Bool

    var body: some View {
        let list = changes.list
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Text("Compare with").font(.system(size: 11.5)).foregroundStyle(Theme.secondary)
                Picker("Compare with", selection: Binding(get: { changes.base }, set: { changes.setBase($0) })) {
                    Text("Last commit").tag(CodeChangesModel.Base.lastCommit)
                    Text("Branch point").tag(CodeChangesModel.Base.branchPoint)
                }
                .pickerStyle(.menu).labelsHidden().fixedSize()
                Spacer(minLength: 0)
            }
            .padding(.leading, 12).padding(.trailing, 8).frame(height: 32)
            if changes.readOnly, !changes.baseName.isEmpty {
                Text("Everything on this branch since it left \(changes.baseName). Read only.")
                    .font(.system(size: 11)).foregroundStyle(Theme.secondary).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12).padding(.bottom, 6)
            }
            Rectangle().fill(Theme.line).frame(height: 1)
            if let note = list.note {
                empty(note)
            } else if list.all.isEmpty {
                empty(changes.readOnly ? "Nothing differs from \(changes.baseName.isEmpty ? "the branch point" : changes.baseName)." : "No changes. Everything is committed.")
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            group("Branch changes", list.branch, bulk: nil)
                            group("Staged", list.staged, bulk: ("Unstage all", { changes.unstage(list.staged) }))
                            group("Changes", list.unstaged, bulk: ("Stage all", { changes.stage(list.unstaged) }))
                            group("Untracked", list.untracked, bulk: ("Stage all", { changes.stage(list.untracked) }))
                        }
                        .padding(.horizontal, 6).padding(.vertical, 4)
                    }
                    .onChange(of: changes.picked) { if let id = changes.picked { proxy.scrollTo(id) } }
                }
                .focusable().focused($focused).focusEffectDisabled()
                .onKeyPress(.downArrow) { move(1); return .handled }
                .onKeyPress(.upArrow) { move(-1); return .handled }
                .onKeyPress(.return) { if let c = current { Task { await changes.show(c) } }; return .handled }
                .onKeyPress(.space) { if let c = current { toggleStage(c) }; return .handled }
            }
            if !changes.readOnly && changes.list.note == nil { CodeCommitBox(changes: changes) }
        }
        .panel()
        .onAppear { focused = true }
        .overlay(alignment: .bottom) {
            if changes.readOnly, let why = changes.problem { Text(why).font(.system(size: 11)).foregroundStyle(Theme.error).padding(8) }
        }
    }

    private var current: Change? { changes.list.all.first { $0.id == changes.picked } }

    private func move(_ by: Int) {
        let all = changes.list.all
        guard !all.isEmpty else { return }
        let i = all.firstIndex { $0.id == changes.picked }.map { min(max($0 + by, 0), all.count - 1) } ?? (by > 0 ? 0 : all.count - 1)
        changes.picked = all[i].id
    }

    private func toggleStage(_ c: Change) {
        switch c.group {
        case .staged: changes.unstage([c])
        case .unstaged, .untracked: changes.stage([c])
        case .branch: break
        }
    }

    @ViewBuilder private func group(_ title: String, _ items: [Change], bulk: (String, () -> Void)?) -> some View {
        if !items.isEmpty {
            HStack(spacing: 6) {
                Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.secondary)
                Text("\(items.count)").font(.system(size: 11)).foregroundStyle(Theme.secondary)
                Spacer(minLength: 4)
                if let bulk, !changes.readOnly { Button(bulk.0, action: bulk.1).buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(Theme.accent) }
            }
            .padding(.horizontal, 6).frame(height: 24).padding(.top, 4)
            ForEach(items) { c in
                CodeChangeRow(change: c, selected: c.id == changes.picked, open: { focused = true; Task { await changes.show(c) } },
                              stage: { changes.stage([c]) }, unstage: { changes.unstage([c]) }, revert: { confirmRevert(c) })
                    .id(c.id)
            }
        }
    }

    private func empty(_ text: String) -> some View {
        Text(text).font(.system(size: 12)).foregroundStyle(Theme.secondary).multilineTextAlignment(.center)
            .padding(16).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// The change is lost, so the file is named and asked about first.
    private func confirmRevert(_ c: Change) {
        let alert = NSAlert()
        if c.group == .untracked {
            alert.messageText = "Move \u{201C}\(c.path)\u{201D} to the Trash?"
            alert.informativeText = "Git does not know this file, so it can only be put back from the Trash."
            alert.addButton(withTitle: "Move to Trash")
        } else {
            alert.messageText = "Revert \u{201C}\(c.path)\u{201D}?"
            alert.informativeText = "Its changes are lost. It goes back to what is staged" + (code.dirty.contains(root + "/" + c.path) ? ", and edits not yet saved in the editor are dropped too." : ".")
            alert.addButton(withTitle: "Revert")
        }
        alert.addButton(withTitle: "Cancel")
        alert.buttons[0].hasDestructiveAction = true
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        changes.discard(c)
    }
}
