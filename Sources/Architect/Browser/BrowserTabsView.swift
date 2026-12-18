import SwiftUI

/// The strip over the browser: its open tabs and the new-tab button.
struct BrowserTabsView: View {
    @EnvironmentObject private var browser: BrowserModel
    let project: UUID

    var body: some View {
        let tabs = browser.tabs(of: project)
        VStack(spacing: 0) {
            HStack(spacing: Space.xs) {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: Space.xxs) {
                            ForEach(tabs.pages) { Tab(page: $0, active: $0 === tabs.active, project: project) }
                        }
                    }
                    .onChange(of: tabs.active.id) { _, id in proxy.scrollTo(id) }
                }
                IconButton("plus", "New tab (⌘T)") { browser.newTab(in: project) }
            }
            .padding(.horizontal, Space.s).frame(height: Height.bar).background(Theme.window)
            Rectangle().fill(Theme.line).frame(height: 1)
        }
    }

    private struct Tab: View {
        @EnvironmentObject private var browser: BrowserModel
        @ObservedObject var page: BrowserPage
        let active: Bool
        let project: UUID
        @State private var hover = false

        var body: some View {
            let name = BrowserScan.tabName(title: page.title, url: page.url)
            HStack(spacing: Space.xs) {
                Text(name).font(.ui(.body)).foregroundStyle(active ? Theme.primary : Theme.secondary)
                    .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                Button { browser.close(page, in: project) } label: {
                    Image(systemName: "xmark").font(.ui(.glyph, .bold)).foregroundStyle(Theme.secondary)
                        .frame(width: 16, height: 16)
                }
                .buttonStyle(RowStyle(radius: Radius.s)).opacity(active || hover ? 1 : 0).animation(Motion.fast, value: hover).accessibilityLabel("Close \(name)")
            }
            .padding(.leading, Space.m).padding(.trailing, Space.xs).frame(width: 160, height: Height.control)
            .hoverRow(selected: active)
            .onHover { hover = $0 }
            .keyRow { browser.activate(page, in: project) }
            .contextMenu {
                Button("Close") { browser.close(page, in: project) }
                Button("Close Others") { for p in browser.tabs(of: project).pages where p !== page { browser.close(p, in: project) } }
            }
            .help(page.url?.absoluteString ?? name)
            .accessibilityAddTraits(active ? [.isButton, .isSelected] : .isButton)
        }
    }
}
