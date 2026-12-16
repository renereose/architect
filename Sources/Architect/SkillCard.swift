import SwiftUI

extension ClaudeItem {
    var color: Color { kind == .command ? Theme.accent : kind == .agent ? Color(hex: 0x6AA9FF) : Theme.green }
    var kindLabel: String { kind.rawValue.capitalized }
}

struct SkillCard: View {
    let item: ClaudeItem
    let names: [String: String]  // id -> name

    var body: some View {
        let usedBy = item.usedBy.compactMap { names[$0] }.joined(separator: ", ")
        let uses = item.uses.compactMap { names[$0] }.joined(separator: ", ")
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(item.name).font(.system(size: 13, weight: .semibold, design: .monospaced)).foregroundStyle(Theme.primary).lineLimit(1)
                Spacer()
                Text(item.kindLabel).font(.system(size: 12)).foregroundStyle(item.color)
            }
            if item.kind == .skill, !usedBy.isEmpty { line("Used by " + usedBy) }
            else if item.kind != .skill, !item.model.isEmpty { line(item.model) }
            if !item.description.isEmpty {
                Text(item.description).font(.system(size: 12)).foregroundStyle(Theme.terminalText).lineLimit(4)
            }
            if !uses.isEmpty { Text("Uses: " + uses).font(.system(size: 12)).foregroundStyle(Theme.secondary) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 10))
        .contextMenu { Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.file)]) } }
    }

    private func line(_ s: String) -> some View { Text(s).font(.system(size: 12)).foregroundStyle(Color(hex: 0x9CC5FF)) }
}
