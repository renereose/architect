import SwiftUI
import WebKit

/// A plugin's panel, wherever it is mounted: its page in a shut-in web view (PanelWeb). The web view is made when
/// the panel appears and goes with it; a change to what the plugin is granted makes a new one, since its network
/// block is set when it is made.
struct PluginPanelView: View {
    let panel: MountedPanel
    let project: UUID
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var terminals: Terminals
    @EnvironmentObject private var code: CodeModel

    var body: some View {
        let granted = PluginManager.shared.granted(panel.plugin)
        PanelHost(make: { [store, terminals, code, panel, project] in
            let bridge = PluginBridge(panel: panel, project: project, store: store, manager: .shared)
            bridge.openFile = { [weak code] path, line, p in
                guard let code else { return }
                code.open(path, in: p.activePath)
                UserDefaults.standard.set(p.id.uuidString, forKey: "selectedProject")
                UserDefaults.standard.set(ProjectTab.code.rawValue, forKey: "tab")
                if let line { Task { await code.editor.reveal(path, line: line) } }
            }
            bridge.runLine = { [weak terminals] line, p in
                if let terminals { PluginManager.runInTerminal(line, in: p, terminals: terminals) }
            }
            return PanelWeb(bridge: bridge, network: granted.contains("network"), palette: Theme.palette)
        }, palette: Theme.palette)
        .id(granted)
    }
}

private struct PanelHost: NSViewRepresentable {
    let make: () -> PanelWeb
    let palette: Palette

    final class Coordinator { let web: PanelWeb; init(_ web: PanelWeb) { self.web = web } }
    func makeCoordinator() -> Coordinator { Coordinator(make()) }
    func makeNSView(context: Context) -> WKWebView { context.coordinator.web.view }
    func updateNSView(_ view: WKWebView, context: Context) { context.coordinator.web.use(palette) }
}
