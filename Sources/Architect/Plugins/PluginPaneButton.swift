import SwiftUI

/// A plugin's button in a terminal pane's header: its panel opens in a popover under it.
struct PluginPaneButton: View {
    let panel: MountedPanel
    let project: UUID
    @State private var open = false
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var terminals: Terminals
    @EnvironmentObject private var code: CodeModel

    var body: some View {
        IconButton(panel.panel.icon, panel.panel.title, on: open) { open.toggle() }
            .popover(isPresented: $open, arrowEdge: .bottom) {
                // handed on as the Docker sheet does: a popover is not sure to inherit them
                PluginPanelView(panel: panel, project: project).frame(width: 380, height: panel.panel.height)
                    .environmentObject(store).environmentObject(terminals).environmentObject(code)
            }
    }
}

extension MountedPanel {
    /// The panes' buttons of the plugins that are on, for one project.
    @MainActor static func paneButtons(for project: UUID) -> [MountedPanel] {
        paneButtons.shown(in: project).filter { $0.project == nil || $0.project == project }
    }
}
