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
                ProjectTabs(tab: $tab).layoutPriority(1)
            }
            .padding(.horizontal, 10).frame(height: Theme.barHeight).padding(.bottom, 4)
            .background(WindowDragArea())
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
                .panelled(tab)
                .padding(.trailing, 8).padding(.bottom, 8).padding(.leading, sidebar ? 0 : 8)
        }
        .buttonStyle(ArchButton())  // every text button below that does not pick its own style
    }

    @ViewBuilder private var content: some View {
        switch tab {
        case .overview: OverviewView(project: $project, tab: $tab)
        case .tasks: TasksView(project: $project)
        case .sessions: SessionsView(project: project)
        case .code: CodeView(project: project)
        case .disk: DiskView(project: project)
        case .runs: RunsView(project: project)
        case .skills: SkillsView(project: project)
        case .decisions: DecisionsView(project: $project)
        case .runtime: RuntimeView(project: project, tab: $tab)
        case .architecture: ArchitectureView(project: project, tab: $tab)
        case .browser: BrowserView(project: $project)
        }
    }
}

private extension View {
    /// Sessions, Code and Browser lay out their own panels; every other tab is one.
    @ViewBuilder func panelled(_ tab: ProjectTab) -> some View {
        if [.sessions, .code, .browser].contains(tab) { self } else { panel() }
    }
}
