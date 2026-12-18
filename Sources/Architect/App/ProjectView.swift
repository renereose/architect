import SwiftUI

struct ProjectView: View {
    @Binding var project: Project
    @Binding var tab: ProjectTab
    @AppStorage("sidebar") private var sidebar = true

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                if !sidebar {
                    IconButton("sidebar.left", "Show sidebar (⌘B)") { sidebar = true }.padding(.leading, Theme.trafficLights)
                }
                Text(project.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.primary)
                    .lineLimit(1).fixedSize().help(project.activePath.abbreviatingHome)
                BranchMenu(project: $project)
                Spacer(minLength: 8)
                ProjectTabs(tab: $tab, project: project.id).layoutPriority(1)
            }
            .padding(.horizontal, 10).frame(height: Theme.barHeight).padding(.bottom, 4)
            .background(WindowDragArea())
            let entry = TabEntry.shown(tab, in: project.id)
            entry.view($project, $tab).id(entry.id).frame(maxWidth: .infinity, maxHeight: .infinity)
                .panelled(entry.panelled)
                .padding(.trailing, 8).padding(.bottom, 8).padding(.leading, sidebar ? 0 : 8)
        }
        .buttonStyle(ArchButton())  // every text button below that does not pick its own style
    }
}

private extension View {
    @ViewBuilder func panelled(_ on: Bool) -> some View {
        if on { panel() } else { self }
    }
}
