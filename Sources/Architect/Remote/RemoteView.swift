import SwiftUI
import WebKit

/// A project of another computer: Architect's own page from there, with this Mac's browser over its Browser tab.
struct RemoteView: View {
    let computer: RemoteComputer
    @AppStorage("sidebar") private var sidebar = true

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: Space.m) {
                if !sidebar {
                    IconButton("sidebar.left", "Show sidebar (⌘B)") { sidebar = true }.padding(.leading, Theme.trafficLights)
                }
                RemoteStatus(computer: computer)
                Spacer()
            }
            .padding(.horizontal, Space.m).frame(height: Theme.barHeight).padding(.bottom, Space.xs)
            .background(WindowDragArea())
            ZStack(alignment: .top) {
                Page(view: computer.page.view)
                if let b = computer.browser, computer.state == .online {
                    RemoteBrowser(computer: computer, shown: b).padding(.top, b.top).background(alignment: .bottom) { Theme.window.padding(.top, b.top) }
                }
                if computer.state != .online { cover }
            }
            .panel()
            .padding(.trailing, Space.m).padding(.bottom, Space.m).padding(.leading, sidebar ? 0 : 8)
        }
        .buttonStyle(ArchButton())
    }

    /// Over the page while there is no connection. What was typed there stays, and stays readable.
    private var cover: some View {
        VStack(spacing: Space.m) {
            if case .offline(let why) = computer.state {
                Text("\(computer.name) can't be reached").font(.ui(.large, .semibold)).foregroundStyle(Theme.primary)
                Text("Is it on, and are you signed in there? Architect keeps trying.").foregroundStyle(Theme.secondary)
                Text(why).font(.ui(.caption)).foregroundStyle(Theme.secondary)
                Button("Try Now") { computer.connect() }
            } else {
                ProgressView().controlSize(.small)
                Text("Connecting to \(computer.name)…").foregroundStyle(Theme.secondary)
            }
        }
        .font(.ui(.body)).multilineTextAlignment(.center).padding(Space.xxl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.bg.opacity(0.88))
    }

    private struct Page: NSViewRepresentable {
        let view: WKWebView
        func makeNSView(context: Context) -> NSView {
            let host = NSView()
            view.removeFromSuperview()
            view.frame = host.bounds
            view.autoresizingMask = [.width, .height]
            host.addSubview(view)
            DispatchQueue.main.async { view.window?.makeFirstResponder(view) }  // so its shortcuts work at once
            return host
        }
        func updateNSView(_ v: NSView, context: Context) {}
    }
}
