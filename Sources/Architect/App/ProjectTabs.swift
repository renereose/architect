import SwiftUI

enum ProjectTab: String, CaseIterable, Identifiable {
    case overview = "Overview", tasks = "Tasks", sessions = "Sessions", code = "Code", browser = "Browser", runs = "Agent runs"
    case skills = "Skills & agents", decisions = "Decisions", runtime = "Runtime", architecture = "Architecture", disk = "Disk"
    var id: String { rawValue }

    var icon: String {
        switch self {
        case .overview: "square.grid.2x2"
        case .tasks: "checklist"
        case .sessions: "terminal"
        case .code: "chevron.left.forwardslash.chevron.right"
        case .browser: "globe"
        case .runs: "point.3.connected.trianglepath.dotted"
        case .skills: "wand.and.stars"
        case .decisions: "signpost.right"
        case .runtime: "bolt.horizontal"
        case .architecture: "square.stack.3d.up"
        case .disk: "internaldrive"
        }
    }
}

/// The project's tabs, as icons. The current one also shows its name, or every one does when Settings asks for
/// tab names and the window is wide enough for them.
struct ProjectTabs: View {
    @Binding var tab: ProjectTab

    var body: some View {
        if Preferences.shared.tabNames {
            ViewThatFits(in: .horizontal) { tabs(named: true); tabs(named: false) }
        } else {
            tabs(named: false)
        }
    }

    private func tabs(named: Bool) -> some View {
        HStack(spacing: 1) {
            ForEach(Array(ProjectTab.allCases.enumerated()), id: \.element) { i, t in
                Button { tab = t } label: {
                    HStack(spacing: 5) {
                        Image(systemName: t.icon).font(.system(size: 11))
                        if named || tab == t { Text(t.rawValue).font(.system(size: 12, weight: .medium)).fixedSize() }
                    }
                    .foregroundStyle(tab == t ? Theme.primary : Theme.secondary)
                    .padding(.horizontal, 8).frame(height: 26)
                    .hoverRow(selected: tab == t)
                }
                .buttonStyle(.plain)
                .help(t.rawValue + (i < 9 ? " (⌘\(i + 1))" : ""))
                .accessibilityLabel(t.rawValue)
            }
        }
    }
}
