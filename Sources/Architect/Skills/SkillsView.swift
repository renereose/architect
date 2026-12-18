import SwiftUI

/// The Skills & agents tab: this project's .claude commands, agents and skills, and who calls whom.
struct SkillsView: View {
    let project: Project
    @State private var items: [ClaudeItem] = []
    @State private var selected: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.xl) {
                Text("Read from this project's .claude folder: commands, agents and skills, and who calls whom.")
                    .font(.ui(.large)).foregroundStyle(Theme.secondary)
                if !items.isEmpty {
                    SkillsGraphView(items: items, selected: $selected)
                    let names = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0.name) })
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 240), spacing: Space.l, alignment: .top)], spacing: Space.l) {
                        ForEach(items) { SkillCard(item: $0, names: names) }
                    }
                }
            }
            .padding(Space.xl).frame(maxWidth: .infinity, alignment: .leading)
        }
        .overlay { if items.isEmpty { EmptyState("wand.and.stars", "No commands, agents or skills in this project's .claude folder yet.") } }
        .background(Theme.bg)
        .task(id: project.activePath) {
            let root = project.activePath
            while !Task.isCancelled {
                let found = await Task.detached { ClaudeScan.scan(root) }.value
                if found != items { items = found }
                await pollPause(5)
            }
        }
    }
}
