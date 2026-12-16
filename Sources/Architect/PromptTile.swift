import SwiftUI

/// The small rounded icon tile for the program running in a terminal, used in sidebar rows and pane headers.
struct PromptTile: View {
    /// Foreground process name.
    var title = ""

    var body: some View {
        Group {
            switch title {
            case "claude": Image(systemName: "asterisk").font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
            case "node", "npm", "pnpm", "yarn", "bun": Image(systemName: "hexagon.fill").font(.system(size: 9)).foregroundStyle(.white)
            default: Text(">_").font(.system(size: 8, weight: .bold, design: .monospaced)).foregroundStyle(Theme.green)
            }
        }
        .frame(width: 20, height: 16)
        .background(RoundedRectangle(cornerRadius: 5).fill(fill))
        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(.white.opacity(0.12), lineWidth: 1))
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
