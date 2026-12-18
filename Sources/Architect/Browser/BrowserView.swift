import SwiftUI

/// The Browser tab: the project's own pages with a console and network log beside them.
struct BrowserView: View {
    @Binding var project: Project
    @EnvironmentObject private var terminals: Terminals
    @EnvironmentObject private var model: BrowserModel
    @State private var cards: [RuntimeCard] = []

    var body: some View {
        let _ = model.paths[project.id] = project.path  // so the project's own browser setting applies to its next tab
        Content(page: model.page(for: project.id), project: $project, cards: cards)
            .task(id: project.activePath) {
                let roots = Array(Set([project.path, project.activePath]))
                while !Task.isCancelled {
                    let mine = terminals.sessions(of: project.id)
                    let found = await Task.detached { RuntimeScan.snapshot(roots: roots, sessions: mine) }.value
                        .filter { $0.name != "claude" }  // it listens on a port of its own that is not a page
                    if found != cards { cards = found }
                    let ports = Set(found.flatMap(\.ports))
                    if !model.autoLoaded.contains(project.id), model.page(for: project.id).url == nil, ports.count == 1, let p = ports.first {
                        model.autoLoaded.insert(project.id)
                        model.page(for: project.id).go(String(p))
                    }
                    await pollPause(3)
                }
            }
    }

    private struct Content: View {
        @ObservedObject var page: BrowserPage
        @Binding var project: Project
        let cards: [RuntimeCard]
        /// Starts as the owner set it (Settings > Browser); the button changes it until the tab is left.
        @State private var console = Preferences.shared[.browserOpenConsole]
        @FocusState private var typing: Bool

        private var ports: [Int] { Array(Set(cards.flatMap(\.ports))).sorted() }
        private func server(_ port: Int) -> String {
            (cards.first { $0.ports.contains(port) }?.name ?? "Server") + " :" + String(port)
        }

        var body: some View {
            HSplitView {
                VStack(spacing: 0) {
                    BrowserTabsView(project: project.id)
                    toolbar
                    ZStack {
                        if page.url == nil && !page.loading && page.disconnected == nil { hint }
                        else if let tab = page.chromium { ChromiumPlaceholder(page: page, tab: tab) }
                        else { BrowserWeb(page: page).id(page.id) }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .panel()
                .frame(minWidth: 400, maxWidth: .infinity)
                .padding(.trailing, console ? 3 : 0)
                .layoutPriority(1)
                if console {
                    ConsolePanel(page: page, project: $project).panel()
                        .frame(minWidth: 280, idealWidth: 340, maxWidth: 640).padding(.leading, Space.xxs)
                }
            }
            .onChange(of: page.id) { typing = page.url == nil && !page.loading }  // a blank tab is there to be typed in
        }

        private var toolbar: some View {
            let errors = page.log.filter { $0.kind == "error" }.count
            return HStack(spacing: Space.xxs) {
                IconButton("chevron.left", "Back (⌘[)", action: page.back).disabled(!page.canGoBack).keyboardShortcut("[")
                IconButton("chevron.right", "Forward (⌘])", action: page.forward).disabled(!page.canGoForward).keyboardShortcut("]")
                IconButton(page.loading ? "xmark" : "arrow.clockwise", page.loading ? "Stop" : "Reload (⌘R)") {
                    if page.loading { page.stop() } else { page.reload() }
                }
                .disabled(page.url == nil).keyboardShortcut("r")
                address.padding(.horizontal, Space.s)
                IconButton("safari", "Open in your default browser") { if let u = page.url { NSWorkspace.shared.open(u) } }
                    .disabled(page.url == nil)
                IconButton("sidebar.right", console ? "Hide console (⌥⌘J)" : "Show console (⌥⌘J)", on: console) { console.toggle() }
                    .keyboardShortcut("j", modifiers: [.command, .option])
                    .overlay(alignment: .topTrailing) {
                        if !console, errors > 0 { Circle().fill(Theme.error).frame(width: 6, height: 6).offset(x: -3, y: 4).help("\(errors) errors") }
                    }
            }
            .padding(.horizontal, Space.m).frame(height: Height.bar).background(Theme.window)
            .overlay(alignment: .bottom) {
                ZStack(alignment: .leading) {
                    Rectangle().fill(Theme.line).frame(height: 1)
                    if page.loading {
                        GeometryReader { g in Rectangle().fill(Theme.accent).frame(width: g.size.width * page.progress) }.frame(height: 2)
                    }
                }
            }
        }

        private var address: some View {
            HStack(spacing: Space.s) {
                Image(systemName: page.url?.scheme == "https" ? "lock.fill" : "globe").font(.ui(.tiny)).foregroundStyle(Theme.secondary)
                TextField("Type an address or a port", text: $page.address)
                    .textFieldStyle(.plain).font(.ui(.body)).foregroundStyle(Theme.primary)
                    .focused($typing)
                    .onSubmit { typing = false; page.go(page.address) }
                    .onExitCommand { typing = false; page.address = page.url?.absoluteString ?? "" }
                if !ports.isEmpty {
                    Menu {
                        ForEach(ports, id: \.self) { p in Button(server(p)) { page.go(String(p)) } }
                    } label: {
                        Text(BrowserScan.port(of: page.url).flatMap { ports.contains($0) ? server($0) : nil } ?? "\(ports.count) running")
                            .font(.ui(.caption)).foregroundStyle(Theme.accent)
                    }
                    .menuStyle(.borderlessButton).fixedSize().help("This project's running servers")
                }
            }
            .padding(.horizontal, Space.m).frame(height: Height.control)
            .background(Theme.inset, in: RoundedRectangle(cornerRadius: Radius.m))
            .overlay(RoundedRectangle(cornerRadius: Radius.m).strokeBorder(typing ? Theme.focus : Theme.line, lineWidth: 1).allowsHitTesting(false))
            .background {
                Button("Edit address") { typing = true }.keyboardShortcut("l").opacity(0).accessibilityHidden(true)
            }
        }

        private var hint: some View {
            EmptyState("globe", "Type an address, or start a server in this project: its port shows up here.",
                       action: ports.first.map { p in ("Open " + server(p), { page.go(String(p)) }) })
        }
    }
}
