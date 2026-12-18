import SwiftUI
import AppKit

/// Hosts the cached terminal NSView for a session.
struct TerminalHost: NSViewRepresentable {
    let terminals: Terminals
    let id: String
    let project: UUID
    let cwd: String
    let focused: Bool
    let palette: Palette

    func makeNSView(context: Context) -> NSView {
        terminals.view(for: id, project: project, cwd: cwd)
    }

    func updateNSView(_ view: NSView, context: Context) {
        terminals.paint(id, palette)
        guard focused else { return }
        DispatchQueue.main.async {
            if let w = view.window, w.firstResponder !== view { w.makeFirstResponder(view) }
        }
    }
}

/// A rounded panel with a header (glyph, process, path, controls) around one terminal. Files and images dropped
/// on it are pasted as paths.
struct TerminalPane: View {
    @EnvironmentObject private var terminals: Terminals
    let project: Project
    let id: String
    let focused: Bool
    let outlined: Bool  // focused, and not the only pane
    @State private var hover = false
    @State private var dropping = false

    var body: some View {
        let info = terminals.sessions.first { $0.id == id }
        let cwd = info?.cwd ?? project.activePath
        let claude = info?.title == "claude"
        let mark = terminals.mark(id)
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                PromptTile(title: info?.title ?? "", mark: mark)
                Text(info.map(terminals.name) ?? "shell").font(.system(size: 12, weight: .medium))
                    .foregroundStyle(focused ? Theme.primary : Theme.secondary).lineLimit(1).layoutPriority(1)
                if let mark { WorkStatusMark(mark: mark, label: true) }
                Text(cwd.abbreviatingHome)
                    .font(.system(size: 11.5)).foregroundStyle(Theme.secondary)
                    .lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 4)
                HStack(spacing: 0) {
                    IconButton("rectangle.split.2x1", "Split right (⌘D)") { terminals.newTerminal(in: project.id, .right, from: id) }
                    IconButton("rectangle.split.1x2", "Split down (⇧⌘D)") { terminals.newTerminal(in: project.id, .below, from: id) }
                    IconButton("xmark", "Close pane; the terminal keeps running (⌘W)") { terminals.hide(id, in: project.id) }
                }
                .opacity(focused || hover ? 1 : 0)
            }
            .padding(.leading, 12).padding(.trailing, 6).frame(height: 34)
            TerminalHost(terminals: terminals, id: id, project: project.id, cwd: cwd, focused: focused, palette: Theme.palette)
                .id(terminals.epoch[id] ?? 0)
                .padding(.leading, 10).padding(.bottom, 6)
        }
        .panel(focused: outlined)
        .overlay {
            if dropping {
                RoundedRectangle(cornerRadius: 10).fill(Theme.bg.opacity(0.8))
                    .strokeBorder(Theme.accent, style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
                    .overlay {
                        Label(claude ? "Drop to add to Claude's prompt" : "Drop to paste the path", systemImage: "arrow.down.doc")
                            .font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.primary)
                    }
                    .allowsHitTesting(false)
            }
        }
        .onHover { hover = $0 }
        .onAppear { if NSApp.isActive { terminals.seen(id) } }  // in view; coming back to the app is handled by Terminals
        .onDrop(of: DropFiles.types, isTargeted: $dropping) { providers in
            Task { terminals.paste(files: await DropFiles.paths(providers, claude: claude), into: id) }
            return true
        }
    }
}
