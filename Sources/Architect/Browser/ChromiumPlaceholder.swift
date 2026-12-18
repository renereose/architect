import SwiftUI

/// Where the page would be when it is open in a Chromium browser.
struct ChromiumPlaceholder: View {
    @ObservedObject var page: BrowserPage
    let tab: ChromiumTab

    var body: some View {
        VStack(spacing: Space.l) {
            Image(systemName: page.disconnected == nil ? "macwindow" : "exclamationmark.triangle").font(.ui(.hero)).foregroundStyle(Theme.secondary)
            if let why = page.disconnected {
                Text("Disconnected from \(tab.browser.name)").font(.ui(.large, .semibold)).foregroundStyle(Theme.primary)
                Text(why).font(.ui(.body)).foregroundStyle(Theme.secondary).multilineTextAlignment(.center)
                Button("Reopen") { tab.reopen() }.buttonStyle(ArchButton(primary: true))
            } else {
                Text(page.loading && page.url == nil ? "Opening in \(tab.browser.name)…" : "This page is open in \(tab.browser.name)")
                    .font(.ui(.large, .semibold)).foregroundStyle(Theme.primary)
                if !page.title.isEmpty { Text(page.title).font(.ui(.body)).foregroundStyle(Theme.primary).lineLimit(2) }
                if let u = page.url { Text(u.absoluteString).font(.mono(.caption)).foregroundStyle(Theme.secondary).lineLimit(2) }
                Button("Bring to Front") { tab.bringToFront() }.buttonStyle(ArchButton(primary: true)).disabled(tab.targetId == nil)
            }
        }
        .multilineTextAlignment(.center).padding(Space.xxl).frame(maxWidth: 460)
        .textSelection(.enabled)
    }
}
