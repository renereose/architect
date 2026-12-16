import SwiftUI

/// The Skills & agents tab: this project's .claude commands, agents and skills, and who calls whom.
struct SkillsView: View {
    let project: Project
    @State private var items: [ClaudeItem] = []
    @State private var selected: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Read from this project's .claude folder: commands, agents and skills, and who calls whom.")
                    .font(.system(size: 13)).foregroundStyle(Theme.secondary)
                if items.isEmpty {
                    Text("No commands, agents or skills in this project's .claude folder.").foregroundStyle(Theme.secondary)
                } else {
                    SkillsGraphView(items: items, selected: $selected)
                    let names = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0.name) })
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 240), spacing: 12, alignment: .top)], spacing: 12) {
                        ForEach(items) { SkillCard(item: $0, names: names) }
                    }
                }
            }
            .padding(20).frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Theme.bg)
        .task(id: project.activePath) {
            let root = project.activePath
            while !Task.isCancelled {
                let found = await Task.detached { ClaudeScan.scan(root) }.value
                if found != items { items = found }
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }
}
