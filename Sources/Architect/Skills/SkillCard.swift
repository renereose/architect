import SwiftUI

extension ClaudeItem {
    var color: Color { kind == .command ? Theme.accent : kind == .agent ? Theme.blue : Theme.green }
    var kindLabel: String { kind.rawValue.capitalized }
}

struct SkillCard: View {
    let item: ClaudeItem
    let names: [String: String]  // id -> name

    var body: some View {
        let usedBy = item.usedBy.compactMap { names[$0] }.joined(separator: ", ")
        let uses = item.uses.compactMap { names[$0] }.joined(separator: ", ")
        VStack(alignment: .leading, spacing: Space.s) {
            HStack {
                Text(item.name).font(.mono(.large, .semibold)).foregroundStyle(Theme.primary).lineLimit(1)
                Spacer()
                Text(item.kindLabel).font(.ui(.body)).foregroundStyle(item.color)
            }
            if item.kind == .skill, !usedBy.isEmpty { line("Used by " + usedBy) }
            else if item.kind != .skill, !item.model.isEmpty { line(item.model) }
            if !item.description.isEmpty {
                Text(item.description).font(.ui(.body)).foregroundStyle(Theme.terminalText).lineLimit(4)
            }
            if !uses.isEmpty { Text("Uses: " + uses).font(.ui(.body)).foregroundStyle(Theme.secondary) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Space.l)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Radius.l))
        .contextMenu { if Far.at(item.file) == nil { Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.file)]) } } }
    }

    private func line(_ s: String) -> some View { Text(s).font(.ui(.body)).foregroundStyle(Theme.blue) }
}
