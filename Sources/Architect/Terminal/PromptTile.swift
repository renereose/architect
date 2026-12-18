import SwiftUI

/// The small rounded icon tile for the program running in a terminal, used in sidebar rows and pane headers.
/// An app icon of sorts: its colors are the same in every theme. A ring around it in a theme colour says that Claude
/// in it waits for an answer or finished unseen (see WorkStatusMark, which sits next to it).
struct PromptTile: View {
    /// Foreground process name.
    var title = ""
    var mark: WorkMark?

    var body: some View {
        Group {
            switch title {
            case "claude": Image(systemName: "asterisk").font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
            case "node", "npm", "pnpm", "yarn", "bun": Image(systemName: "hexagon.fill").font(.system(size: 9)).foregroundStyle(.white)
            default: Text(">_").font(.system(size: 8, weight: .bold, design: .monospaced)).foregroundStyle(Color(hex: 0x5FD08A))
            }
        }
        .frame(width: 20, height: 16)
        .background(RoundedRectangle(cornerRadius: 5).fill(fill))
        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(.white.opacity(0.12), lineWidth: 1))
        .overlay {
            // outside the tile, with a gap: the Claude tile is orange itself
            if let mark, mark == .needsInput || mark == .done {
                RoundedRectangle(cornerRadius: 7.5).strokeBorder(WorkStatusMark.color(mark), lineWidth: mark == .needsInput ? 1.5 : 1)
                    .padding(-2.5).allowsHitTesting(false)
            }
        }
    }

    private var fill: Color {
        switch title {
        case "claude": Color(hex: 0xD97757)
        case "node", "npm", "pnpm", "yarn", "bun": Color(hex: 0x4C8B4A)
        default: Color(hex: 0x23282F)
        }
    }
}

extension String {
    var abbreviatingHome: String { (self as NSString).abbreviatingWithTildeInPath }
}
