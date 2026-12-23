import SwiftUI

/// The small rounded icon tile for the program running in a terminal, used in sidebar rows and pane headers.
/// An app icon of sorts, in the theme's colors: Claude orange, Node green, a shell a dark tile with a green prompt. A ring around it in a theme colour says that Claude
/// in it waits for an answer or finished unseen (see WorkStatusMark, which sits next to it).
struct PromptTile: View {
    /// Foreground process name.
    var title = ""
    var mark: WorkMark?

    var body: some View {
        Group {
            switch title {
            case "claude": Image(systemName: "asterisk").font(.ui(.tiny, .bold)).foregroundStyle(Theme.on(.orange))
            case "node", "npm", "pnpm", "yarn", "bun": Image(systemName: "hexagon.fill").font(.ui(.tiny)).foregroundStyle(Theme.on(.green))
            default: Text(">_").font(.mono(.glyph, .bold)).foregroundStyle(Theme.green)
            }
        }
        .frame(width: 20, height: 16)
        .background(RoundedRectangle(cornerRadius: Radius.s).fill(fill))
        .overlay(RoundedRectangle(cornerRadius: Radius.s).strokeBorder(Theme.primary.opacity(0.12), lineWidth: 1))
        .overlay {
            // outside the tile, with a gap: the Claude tile is orange itself
            if let mark, mark == .needsInput || mark == .done {
                RoundedRectangle(cornerRadius: Radius.m).strokeBorder(WorkStatusMark.color(mark), lineWidth: mark == .needsInput ? 1.5 : 1)
                    .padding(-2.5).allowsHitTesting(false)
            }
        }
    }

    private var fill: Color {
        switch title {
        case "claude": Theme.orange
        case "node", "npm", "pnpm", "yarn", "bun": Theme.green
        default: Theme.inset
        }
    }
}

extension String {
    var abbreviatingHome: String { hasPrefix("/pc:") ? FarPath.native(self) : (self as NSString).abbreviatingWithTildeInPath }
}
