import SwiftUI

/// The board or the list, or one task in full in its place. As in Linear: a click opens a task, ⌘-click or X selects,
/// Space peeks; Escape or the back button returns with the selection kept. Every key is a command (TaskKeys), run
/// by the key monitor here while the board is in front. The actions are in TaskActions.swift.
struct TasksView: View {
    @EnvironmentObject var terminals: Terminals
    @Binding var project: Project
    @AppStorage("tab") var tab: ProjectTab = .tasks
    /// The task shown in full, and a new one being written.
    @State var opened: UUID?
    @State var draft: TaskItem?
    @State var peek: UUID?
    @State var deleting: [TaskItem] = []
    @State var spot: DropSpot?
    /// The search, which is not part of a view and not saved.
    @State var query = ""
    /// The selected tasks, and the one the arrow keys are on.
    @State var selection: Set<UUID> = []
    @State var cursor: UUID?
    @State var heights: [UUID: CGFloat] = [:]
    /// A move to done that would leave sub-tasks open, waiting for an answer.
    @State var closing: Closing?
    /// A blocked task waiting for "send anyway".
    @State var sending: UUID?
    @State var settings = false
    /// The small filterable menu of S, P, L, A, E, ⇧D, ⌘K and F, with the tasks it acts on.
    @State var menu: TaskMenuState?
    @State var savingView = false
    /// Who "A" offers besides you and plain Claude: the commands and agents found for the project.
    @State var choices: (commands: [String], agents: [String]) = ([], [])
    @State var keyMonitor: Any?
    /// Tells the key monitor which window the board is in.
    @State var anchor = NSView()
    @FocusState var boardFocus: Bool
    @FocusState var searchFocus: Bool

    struct Closing { var ids: Set<UUID>; var status: TaskStatus; var before: UUID?; var parents: [UUID] }

    var body: some View {
        Group {
            if draft != nil {
                // A view that goes away writes its last edits: once the draft is gone they have nowhere to go.
                detail(Binding(get: { draft ?? TaskItem(title: "") }, set: { if draft != nil { draft = $0 } }), isDraft: true)
            } else if let opened, project.tasks.task(opened) != nil {
                detail(Binding(get: { project.tasks.task(opened) ?? TaskItem(title: "") }, set: { new in project.tasks.set(opened) { $0 = new } }), isDraft: false)
                    .id(opened)
            } else {
                board
            }
        }
        .transition(.asymmetric(insertion: .opacity, removal: .identity))
        .animation(Motion.fast, value: draft == nil ? opened : draft?.id)
        .background(TaskWindowAnchor(view: anchor))
        .overlay(alignment: .top) {
            if let m = menu {
                ZStack(alignment: .top) {
                    Color.clear.contentShape(Rectangle()).onTapGesture(perform: closeMenu)
                    TaskQuickMenu(title: menuTitle(m), items: { menuItems(m, $0) }, onClose: closeMenu).padding(.top, Space.xxxl).id(m.kind)
                        .transition(.opacity.combined(with: .scale(scale: 0.98, anchor: .top)))
                }
            }
        }
        .animation(Motion.fast, value: menu == nil)
        .confirmationDialog(deleting.count == 1 ? "Delete \(project.ref(deleting[0])) \u{201C}\(deleting[0].title)\u{201D}?" : "Delete \(deleting.count) tasks?",
                            isPresented: Binding(get: { !deleting.isEmpty }, set: { if !$0 { deleting = [] } })) {
            Button("Delete", role: .destructive) { delete(Set(deleting.map(\.id))) }
        } message: { Text("This can't be undone.") }
        .confirmationDialog(closingTitle, isPresented: Binding(get: { closing != nil }, set: { if !$0 { closing = nil } })) {
            if let c = closing {
                Button("Close Sub-tasks Too") {
                    let subs = c.parents.flatMap { project.tasks.openSubtasks(of: $0) }.map(\.id)
                    project.tasks.move(c.ids.union(subs), to: c.status, before: c.before)
                }
                Button(c.ids.count == 1 ? "Only This Task" : "Only These Tasks") { project.tasks.move(c.ids, to: c.status, before: c.before) }
            }
        } message: { Text("Its sub-tasks that are not done or canceled stay open unless you close them too.") }
        .confirmationDialog(sendingTitle, isPresented: Binding(get: { sending != nil }, set: { if !$0 { sending = nil } })) {
            Button("Send Anyway") { if let id = sending { start(id) } }
        } message: { Text("Claude starts on it although the tasks blocking it are not done.") }
        .task(id: menu?.kind) {
            guard menu?.kind == .assignee else { return }
            let root = project.activePath
            let claude = project.claude
            choices = await Task.detached { SendWith.choices(in: root, config: ClaudeCommand.configDir(claude)) }.value
        }
        .onAppear {
            CommandRegistry.shared.replace(source: TaskKeys.source, with: TaskKeys.commands(title: commandTitle, enabled: enabled, run: perform))
            installKeys()
        }
        .onDisappear {
            CommandRegistry.shared.replace(source: TaskKeys.source, with: [])
            if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
            keyMonitor = nil
        }
    }

    private var closingTitle: String {
        guard let c = closing else { return "" }
        let open = c.parents.flatMap { project.tasks.openSubtasks(of: $0) }.count
        return (c.parents.count == 1 ? project.ref(c.parents[0]) + " has" : "\(c.parents.count) tasks have") + " \(open) open sub-task\(open == 1 ? "" : "s")"
    }

    private var sendingTitle: String {
        guard let id = sending else { return "" }
        return "\(project.ref(id)) is blocked by " + project.tasks.openBlockers(of: id).map(project.ref).joined(separator: ", ")
    }

    // MARK: keys

    /// The board's own key handling, ahead of the focused view and the menus: one place, so a key never runs twice.
    private func installKeys() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            nonisolated(unsafe) let e = event
            return MainActor.assumeIsolated { take(e) } ? nil : e
        }
    }

    private func take(_ e: NSEvent) -> Bool {
        guard let w = e.window, w === anchor.window else { return false }
        if menu != nil, e.keyCode == 53 { closeMenu(); return true }  // Escape, though the menu's field has the keyboard
        let registry = CommandRegistry.shared
        let place = TaskKeys.Place(mainKeyWindow: w.isKeyWindow && w.isMainWindow, sheet: w.attachedSheet != nil,
                                   palette: registry.paletteOpen, typing: w.firstResponder is NSText)
        guard let pressed = TaskKeys.shortcut(key: e.characters(byApplyingModifiers: []), modifiers: e.modifierFlags),
              let c = TaskKeys.command(for: pressed, at: place, in: registry.commands, overrides: registry.overrides) else { return false }
        if !e.isARepeat || TaskKeys.repeating.contains(c.id) { perform(c.id) }
        return true
    }

    // MARK: detail

    private func detail(_ task: Binding<TaskItem>, isDraft: Bool) -> some View {
        TaskDetail(project: $project, task: task, isDraft: isDraft,
                   onBack: { draft = nil; opened = nil; boardFocus = true },
                   onCreate: create,
                   onStatus: { s in
                       if isDraft { draft?.status = s } else { moveTasks([task.wrappedValue.id], to: s) }
                   },
                   onOpen: { id in draft = nil; open(id) },
                   onAddSubtask: { newDraft(parent: task.wrappedValue) },
                   onSend: { sendToDev(task.wrappedValue.id) },
                   onSession: { _ in goToSession(task.wrappedValue.id) },
                   sessionName: { id in terminals.sessions.first { $0.id == id }.map(terminals.name) },
                   onDelete: { delete([task.wrappedValue.id]) })
    }

    // MARK: board

    private var board: some View {
        let shown = arrangement
        // Two rows: what to look at (views, the cycle, new task), then how (search, filters, send with, layout).
        return VStack(alignment: .leading, spacing: Space.m) {
            HStack(spacing: Space.m) {
                TaskViewTabs(project: $project, saving: $savingView)
                Spacer(minLength: Space.m)
                CycleStrip(project: $project)
                IconButton("gearshape", "Task ids…") { settings = true }
                    .popover(isPresented: $settings) { TaskKeyPopover(project: $project) }
                Button("New task") { newDraft() }.buttonStyle(ArchButton(primary: true))
            }
            TaskFilterBar(project: $project, query: $query, searchFocus: $searchFocus, selected: selection.count) { boardFocus = true }
            Group {
                if options.layout == .board {
                    TaskBoardColumns(project: project, groups: shown.groups, lanes: shown.lanes, options: options, selection: selection, cursor: cursor,
                                     spot: $spot, heights: $heights, act: act)
                } else {
                    TaskListView(project: project, groups: shown.groups, options: options, selection: selection, cursor: cursor, act: act)
                }
            }
            .focusable().focusEffectDisabled().focused($boardFocus)
            .overlay(alignment: .topTrailing) { peekPanel }
            .animation(Motion.fast, value: peek)
        }
        .padding(Space.xl)
        .onAppear { boardFocus = true }
    }

    @ViewBuilder private var peekPanel: some View {
        if let peek, let task = project.tasks.task(peek) {
            VStack(alignment: .leading, spacing: 0) {
                TaskPeek(project: project, task: task)
                Button("Open") { open(task.id) }.buttonStyle(ArchButton()).padding([.horizontal, .bottom], Space.l)
            }
            .background(Theme.card, in: RoundedRectangle(cornerRadius: Radius.l))
            .overlay(RoundedRectangle(cornerRadius: Radius.l).strokeBorder(Theme.line, lineWidth: 1).allowsHitTesting(false))
            .shadow(color: .black.opacity(0.3), radius: 10, y: 4)
            .padding(Space.m)
            .transition(.opacity.combined(with: .move(edge: .trailing)))
        }
    }

    /// Moves tasks, asking first when that would close a parent with open sub-tasks.
    func moveTasks(_ ids: Set<UUID>, to status: TaskStatus, before: UUID? = nil) {
        if status == .done {
            let parents = project.tasks.closingWithOpenSubtasks(ids)
            if !parents.isEmpty { closing = Closing(ids: ids, status: status, before: before, parents: parents); return }
        }
        project.tasks.move(ids, to: status, before: before)
    }

    /// Starts Claude on a task, after a confirmation when open tasks block it.
    func sendToDev(_ id: UUID) {
        guard terminals.mayRun() else { return }
        switch project.tasks.sendCheck(id) {
        case .notOpen: return
        case .blocked: sending = id
        case .ok: start(id)
        }
    }

    /// Starts a `claude` session in a new terminal with the task as its prompt, then moves it to In dev, assigned to
    /// what started it and linked to that terminal.
    private func start(_ id: UUID) {
        guard let t = project.tasks.task(id) else { return }
        let with = t.sendWith ?? project.sendWith ?? ""
        guard let session = terminals.startClaude(in: project, prompt: "Task \(project.ref(t)): " + t.prompt, with: with, name: t.title, task: t.id) else { return }
        project.tasks.set(id) {
            $0.status = .dev
            $0.session = TaskSession(id: session, name: SendWith.label(with))
            if $0.assignee == nil { $0.assignee = with }
        }
        Toast.shared.show("Sent \(project.ref(t)) to dev", icon: "paperplane")
    }

    /// Shows the terminal Claude works on the task in, or when that terminal is gone, resumes Claude's session on it.
    func goToSession(_ id: UUID) {
        if let s = project.tasks.task(id)?.session, terminals.sessions.contains(where: { $0.id == s.id }) {
            terminals.show(s.id, in: project.id)
        } else if let c = project.session(for: id), let terminal = terminals.resume(c, in: project) {
            project.tasks.set(id) { $0.session = TaskSession(id: terminal, name: $0.session?.name ?? c.name) }
        } else { return }
        tab = .sessions
    }
}
