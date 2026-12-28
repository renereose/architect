import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// Hosts the cached terminal NSView for a session, and hands it the theme and the terminal settings.
struct TerminalHost: NSViewRepresentable {
    let terminals: Terminals
    let id: String
    let project: Project
    let cwd: String
    let focused: Bool
    let palette: Palette
    let look: TerminalLook

    final class Coordinator { var focused = false }
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSView {
        terminals.view(for: id, project: project.id, root: project.path, cwd: cwd)
    }

    func updateNSView(_ view: NSView, context: Context) {
        terminals.paint(id, palette)
        terminals.apply(id, look)
        let became = focused && !context.coordinator.focused
        context.coordinator.focused = focused
        guard focused else { return }
        DispatchQueue.main.async {
            guard let w = view.window, let r = w.firstResponder else { return }
            if r === view || (r as? NSView)?.isDescendant(of: view) == true { return }  // also its find bar
            if !became, r is NSText { return }  // someone types in a field: a rename, the palette
            w.makeFirstResponder(view)
        }
    }
}

/// A rounded panel with a header (glyph, name, folder, controls) around one terminal. The header is the handle to
/// drag the pane onto a side of another, as a terminal's row in the sidebar is; files and images dropped on it are
/// pasted as paths. With more than one
/// pane, the focused one has an accent border and the others are dimmed.
struct TerminalPane: View {
    @EnvironmentObject private var terminals: Terminals
    let project: Project
    let id: String
    let focused: Bool
    /// The only pane on screen: nothing to tell it from.
    let alone: Bool
    let zoomed: Bool
    let size: CGSize
    @State private var hover = false
    @State private var shown = false
    @State private var dropping = false
    @State private var edge: PaneEdge?

    var body: some View {
        let info = terminals.sessions.first { $0.id == id }
        let ended = terminals.waiting(id, in: project)
        let cwd = info?.cwd ?? ended?.cwd ?? project.activePath
        let claude = info?.title == "claude"
        let mark = terminals.mark(id)
        let padding = CGFloat(Preferences.shared[.terminalPadding])
        VStack(spacing: 0) {
            HStack(spacing: Space.m) {
                PromptTile(title: info?.title ?? (ended == nil ? "" : "claude"), mark: mark)
                Text(info.map(terminals.name) ?? ended?.name ?? "shell").font(.ui(.body, .medium))
                    .foregroundStyle(focused ? Theme.primary : Theme.secondary).lineLimit(1).layoutPriority(1)
                    .onTapGesture(count: 2) { terminals.renaming = id }
                    .help("Double-click to rename")
                if let mark { WorkStatusMark(mark: mark, label: true) }
                Text((info.map(terminals.folder) ?? cwd).abbreviatingHome)
                    .font(.ui(.caption)).foregroundStyle(Theme.secondary)
                    .lineLimit(1).truncationMode(.middle)
                if zoomed {
                    Label("Zoomed", systemImage: "arrow.up.left.and.arrow.down.right")
                        .font(.ui(.tiny, .semibold)).foregroundStyle(Theme.accent).fixedSize()
                        .padding(.horizontal, Space.s).frame(height: 18)
                        .background(Capsule().fill(Theme.accent.opacity(0.15)))
                }
                Spacer(minLength: 4)
                HStack(spacing: 0) {
                    ForEach(MountedPanel.paneButtons(for: project.id)) { PluginPaneButton(panel: $0, project: project.id) }
                    IconButton("rectangle.split.2x1", "Split right (⌘D)") { terminals.newTerminal(in: project.id, .right, from: id) }
                    IconButton("rectangle.split.1x2", "Split down (⇧⌘D)") { terminals.newTerminal(in: project.id, .below, from: id) }
                    if !alone || zoomed {
                        IconButton(zoomed ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                                   zoomed ? "Unzoom (⇧⌘↩)" : "Zoom to fill the tab (⇧⌘↩)", on: zoomed) {
                            terminals.focus(id)
                            terminals.toggleZoom(project.id)
                        }
                    }
                    IconButton("xmark", "Close pane; the terminal keeps running (⌘W)") { terminals.hide(id, in: project.id) }
                }
                .opacity(focused || hover ? 1 : 0)
                .animation(Motion.fast, value: focused || hover)
            }
            .padding(.leading, Space.l).padding(.trailing, Space.s).frame(height: Height.bar)
            .contentShape(Rectangle())
            .simultaneousGesture(TapGesture().onEnded { terminals.focus(id) })
            .onDrag {
                terminals.dragging = id
                return NSItemProvider(object: id as NSString)
            }
            if let ended {
                EmptyState("terminal", "Claude ran here when its terminal ended.", action: ("Resume", { terminals.resume(ended, in: project) }))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle()).onTapGesture { terminals.focus(id) }
            } else if terminals.taken.contains(id) {
                EmptyState("desktopcomputer", "This terminal is shown on another computer now.", action: ("Show It Here", { terminals.takeBack(id) }))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle()).onTapGesture { terminals.focus(id) }
            } else {
                TerminalHost(terminals: terminals, id: id, project: project, cwd: cwd, focused: focused, palette: Theme.palette, look: .current)
                    .id(terminals.epoch[id] ?? 0)
                    .padding(padding)
            }
        }
        .panel()
        // Fades in by itself: an animated frame would resize the running terminals at every step.
        .opacity(shown ? 1 : 0).scaleEffect(shown ? 1 : 0.985)
        .onAppear { withAnimation(Motion.slow) { shown = true } }
        .overlay {
            if !alone {
                RoundedRectangle(cornerRadius: Radius.l)
                    .fill(focused ? Color.clear : Theme.bg.opacity(0.3))
                    .strokeBorder(focused ? Theme.accent : .clear, lineWidth: 1.5)
                    .allowsHitTesting(false)
            }
        }
        .overlay {
            if dropping {
                RoundedRectangle(cornerRadius: Radius.l).fill(Theme.bg.opacity(0.8))
                    .strokeBorder(Theme.accent, style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
                    .overlay {
                        Label(claude ? "Drop to add to Claude's prompt" : "Drop to paste the path", systemImage: "arrow.down.doc")
                            .font(.ui(.large, .medium)).foregroundStyle(Theme.primary)
                    }
                    .allowsHitTesting(false)
            }
        }
        .overlay(alignment: alignment) {
            if let edge {  // where a dragged pane would go
                RoundedRectangle(cornerRadius: Radius.m).fill(Theme.accent.opacity(0.18))
                    .strokeBorder(Theme.accent, lineWidth: 1.5)
                    .frame(width: edge == .left || edge == .right ? size.width / 2 : nil,
                           height: edge == .top || edge == .bottom ? size.height / 2 : nil)
                    .padding(Space.xs)
                    .allowsHitTesting(false)
            }
        }
        .onHover { hover = $0 }
        .onAppear { if NSApp.isActive { terminals.seen(id) } }  // in view; coming back to the app is handled by Terminals
        .onDrop(of: DropFiles.types + [.plainText], delegate: PaneDrop(terminals: terminals, project: project.id, id: id, size: size,
                                                                     claude: claude, dropping: $dropping, edge: $edge))
        // A drag can also end without a word to the pane, so while a drop is marked, watch for the button's release.
        .task(id: dropping || edge != nil) {
            guard dropping || edge != nil else { return }
            while PaneDrop.dragging {
                await pollPause(0.1)
                if Task.isCancelled { return }
            }
            dropping = false
            edge = nil
        }
    }

    private var alignment: Alignment {
        switch edge {
        case .left: .leading
        case .right: .trailing
        case .top: .top
        case .bottom: .bottom
        case nil: .center
        }
    }
}

/// Drops on a pane: files and images are pasted as paths; a pane dragged by its header, or a terminal of the project
/// dragged from the sidebar, goes to the nearest side.
private struct PaneDrop: DropDelegate {
    let terminals: Terminals
    let project: UUID
    let id: String
    let size: CGSize
    let claude: Bool
    @Binding var dropping: Bool
    @Binding var edge: PaneEdge?

    /// A drag lasts as long as a mouse button is held, whichever app it came from.
    static var dragging: Bool { NSEvent.pressedMouseButtons != 0 }

    private func files(_ info: DropInfo) -> Bool { info.hasItemsConforming(to: DropFiles.types) }
    private func pane(_ info: DropInfo) -> Bool {
        guard let from = terminals.dragging, from != id, info.hasItemsConforming(to: [.plainText]) else { return false }
        return terminals.sessions.contains { $0.id == from && $0.project == project.uuidString }
    }

    func validateDrop(info: DropInfo) -> Bool { files(info) || pane(info) }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        // SwiftUI asks once more after `performDrop`, with no `dropExited` to follow: marking the drop then would
        // leave the overlay open.
        let live = Self.dragging
        if files(info) {
            if live, !dropping { dropping = true }
            return DropProposal(operation: .copy)
        }
        guard pane(info) else { return DropProposal(operation: .forbidden) }
        let new = PaneEdge.nearest(info.location, in: size)
        if live, edge != new { edge = new }
        return DropProposal(operation: .move)
    }

    func dropExited(info: DropInfo) {
        dropping = false
        edge = nil
    }

    func performDrop(info: DropInfo) -> Bool {
        defer { dropping = false; edge = nil; terminals.dragging = nil }
        if files(info) {
            let providers = info.itemProviders(for: DropFiles.types), claude = claude, terminals = terminals, id = id
            Task { terminals.paste(files: await DropFiles.paths(providers, claude: claude), into: id) }
            return true
        }
        guard pane(info), let from = terminals.dragging, let provider = info.itemProviders(for: [.plainText]).first else { return false }
        // The dragged text must be that pane's id, or the sidebar row's key for it: a drag that was given up leaves
        // `dragging` behind.
        let terminals = terminals, to = id, project = project, edge = PaneEdge.nearest(info.location, in: size)
        _ = provider.loadObject(ofClass: NSString.self) { text, _ in
            guard let text = text as? String, text == from || text == "t:" + from else { return }
            DispatchQueue.main.async { terminals.move(from, to: to, edge, in: project) }
        }
        return true
    }
}
