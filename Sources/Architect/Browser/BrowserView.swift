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
        @AppStorage("browserConsole") private var console = true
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
                        .frame(minWidth: 280, idealWidth: 340, maxWidth: 640).padding(.leading, 3)
                }
            }
            .onChange(of: page.id) { typing = page.url == nil && !page.loading }  // a blank tab is there to be typed in
        }

        private var toolbar: some View {
            let errors = page.log.filter { $0.kind == "error" }.count
            return HStack(spacing: 2) {
                IconButton("chevron.left", "Back (⌘[)", action: page.back).disabled(!page.canGoBack).keyboardShortcut("[")
                IconButton("chevron.right", "Forward (⌘])", action: page.forward).disabled(!page.canGoForward).keyboardShortcut("]")
                IconButton(page.loading ? "xmark" : "arrow.clockwise", page.loading ? "Stop" : "Reload (⌘R)") {
                    if page.loading { page.stop() } else { page.reload() }
                }
                .disabled(page.url == nil).keyboardShortcut("r")
                address.padding(.horizontal, 6)
                IconButton("safari", "Open in your default browser") { if let u = page.url { NSWorkspace.shared.open(u) } }
                    .disabled(page.url == nil)
                IconButton("sidebar.right", console ? "Hide console (⌥⌘J)" : "Show console (⌥⌘J)", on: console) { console.toggle() }
                    .keyboardShortcut("j", modifiers: [.command, .option])
                    .overlay(alignment: .topTrailing) {
                        if !console, errors > 0 { Circle().fill(Theme.error).frame(width: 6, height: 6).offset(x: -3, y: 4).help("\(errors) errors") }
                    }
            }
            .padding(.horizontal, 8).frame(height: 42).background(Theme.window)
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
            HStack(spacing: 6) {
                Image(systemName: page.url?.scheme == "https" ? "lock.fill" : "globe").font(.system(size: 10)).foregroundStyle(Theme.secondary)
                TextField("Type an address or a port", text: $page.address)
                    .textFieldStyle(.plain).font(.system(size: 12.5)).foregroundStyle(Theme.primary)
                    .focused($typing)
                    .onSubmit { typing = false; page.go(page.address) }
                    .onExitCommand { typing = false; page.address = page.url?.absoluteString ?? "" }
                if !ports.isEmpty {
                    Menu {
                        ForEach(ports, id: \.self) { p in Button(server(p)) { page.go(String(p)) } }
                    } label: {
                        Text(BrowserScan.port(of: page.url).flatMap { ports.contains($0) ? server($0) : nil } ?? "\(ports.count) running")
                            .font(.system(size: 11)).foregroundStyle(Theme.accent)
                    }
                    .menuStyle(.borderlessButton).fixedSize().help("This project's running servers")
                }
            }
            .padding(.horizontal, 10).frame(height: 28)
            .background(Theme.inset, in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(typing ? Theme.focus : Theme.line, lineWidth: 1).allowsHitTesting(false))
            .background {
                Button("Edit address") { typing = true }.keyboardShortcut("l").opacity(0).accessibilityHidden(true)
            }
        }

        private var hint: some View {
            VStack(spacing: 12) {
                Image(systemName: "globe").font(.system(size: 26)).foregroundStyle(Theme.secondary)
                Text("Type an address, or start a server in this project: its port shows up here.")
                    .font(.system(size: 13)).foregroundStyle(Theme.secondary)
                HStack { ForEach(ports, id: \.self) { p in Button("Open " + server(p)) { page.go(String(p)) } } }
            }
        }
    }
}
