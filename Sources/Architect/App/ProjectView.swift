import SwiftUI

struct ProjectView: View {
    @Binding var project: Project
    @Binding var tab: ProjectTab
    @AppStorage("sidebar") private var sidebar = true

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: Space.m) {
                if !sidebar {
                    IconButton("sidebar.left", "Show sidebar (⌘B)") { sidebar = true }.padding(.leading, Theme.trafficLights)
                }
                Text(project.name).font(.ui(.large, .semibold)).foregroundStyle(Theme.primary)
                    .lineLimit(1).fixedSize().help(project.activePath.abbreviatingHome)
                BranchMenu(project: $project)
                ProjectTabs(tab: $tab, project: project.id).padding(.leading, Space.m).layoutPriority(1)
            }
            .padding(.horizontal, Space.m).frame(height: Theme.barHeight).padding(.bottom, Space.xs)
            .background(WindowDragArea())
            let entry = TabEntry.shown(tab, in: project.id)
            entry.view($project, $tab).id(entry.id).frame(maxWidth: .infinity, maxHeight: .infinity)
                .panelled(entry.panelled)
                // The new tab fades in and the old one goes at once: two heavy tabs never draw together for long.
                .transition(.asymmetric(insertion: .opacity, removal: .identity))
                .animation(Motion.fast, value: entry.id)
                .padding(.trailing, Space.m).padding(.bottom, Space.m).padding(.leading, sidebar ? 0 : 8)
        }
        .buttonStyle(ArchButton())  // every text button below that does not pick its own style
    }
}

private extension View {
    @ViewBuilder func panelled(_ on: Bool) -> some View {
        if on { panel() } else { self }
    }
}
