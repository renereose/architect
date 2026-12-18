import SwiftUI

/// Where the page would be when it is open in a Chromium browser.
struct ChromiumPlaceholder: View {
    @ObservedObject var page: BrowserPage
    let tab: ChromiumTab

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: page.disconnected == nil ? "macwindow" : "exclamationmark.triangle").font(.system(size: 26)).foregroundStyle(Theme.secondary)
            if let why = page.disconnected {
                Text("Disconnected from \(tab.browser.name)").font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.primary)
                Text(why).font(.system(size: 12)).foregroundStyle(Theme.secondary).multilineTextAlignment(.center)
                Button("Reopen") { tab.reopen() }.buttonStyle(ArchButton(primary: true))
            } else {
                Text(page.loading && page.url == nil ? "Opening in \(tab.browser.name)…" : "This page is open in \(tab.browser.name)")
                    .font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.primary)
                if !page.title.isEmpty { Text(page.title).font(.system(size: 12.5)).foregroundStyle(Theme.primary).lineLimit(2) }
                if let u = page.url { Text(u.absoluteString).font(.system(size: 11.5, design: .monospaced)).foregroundStyle(Theme.secondary).lineLimit(2) }
                Button("Bring to Front") { tab.bringToFront() }.buttonStyle(ArchButton(primary: true)).disabled(tab.targetId == nil)
            }
        }
        .multilineTextAlignment(.center).padding(24).frame(maxWidth: 460)
        .textSelection(.enabled)
    }
}
