import SwiftUI

/// The browser itself: tabs, address, page and console. For this Mac's projects and for those of another computer.
struct BrowserContent: View {
    @ObservedObject var page: BrowserPage
    let project: UUID
    let servers: [BrowserServer]
    /// Makes a task of what the console shows.
    let addTask: (TaskItem) -> Void
    /// Starts as the owner set it (Settings > Browser); the button changes it until the tab is left.
    @State private var console = Preferences.shared[.browserOpenConsole]
    @FocusState private var typing: Bool

    var body: some View {
        HSplitView {
            VStack(spacing: 0) {
                BrowserTabsView(project: project)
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
                ConsolePanel(page: page, addTask: addTask).panel()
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
            if !servers.isEmpty {
                Menu {
                    ForEach(servers, id: \.self) { s in Button(s.label) { page.go(String(s.port)) } }
                } label: {
                    Text(servers.first { $0.here != nil && $0.here == page.url?.port }?.label ?? "\(servers.count) running")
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
                   action: servers.first.map { s in ("Open " + s.label, { page.go(String(s.port)) }) })
    }
}
