import SwiftUI

/// A file's icon by type, as code editors show it in trees and tabs.
struct FileIcon: View {
    let name: String
    var folder = false
    var open = false

    var body: some View {
        let (symbol, color) = folder ? (open ? "folder" : "folder.fill", Color(hex: 0x7D8CA3)) : Self.look(name)
        Image(systemName: symbol).font(.system(size: 11)).foregroundStyle(color).frame(width: 16)
    }

    private static func look(_ name: String) -> (String, Color) {
        let gray = Theme.secondary, yellow = Color(hex: 0xE5C76B), teal = Color(hex: 0x56B6C2), purple = Color(hex: 0xC792EA)
        return switch (name as NSString).pathExtension.lowercased() {
        case "swift": ("swift", Color(hex: 0xF27A4B))
        case "ts", "tsx", "mts", "cts": ("chevron.left.forwardslash.chevron.right", Theme.blue)
        case "js", "jsx", "mjs", "cjs": ("chevron.left.forwardslash.chevron.right", yellow)
        case "py", "rb", "go", "rs", "java", "kt", "c", "h", "cpp", "cs", "php": ("chevron.left.forwardslash.chevron.right", teal)
        case "html", "xml", "vue", "svelte": ("chevron.left.forwardslash.chevron.right", Color(hex: 0xF27A4B))
        case "css", "scss", "less": ("number", Theme.blue)
        case "json", "jsonc": ("curlybraces", yellow)
        case "yml", "yaml", "toml", "ini", "env", "plist", "conf": ("gearshape", purple)
        case "md", "mdx", "txt", "rst": ("text.alignleft", Theme.blue)
        case "png", "jpg", "jpeg", "gif", "webp", "svg", "ico", "heic": ("photo", Theme.green)
        case "sh", "zsh", "bash", "fish": ("terminal", Theme.green)
        case "sql", "db", "sqlite": ("cylinder", purple)
        case "lock", "resolved": ("lock", gray)
        case "pdf": ("doc.richtext", Theme.error)
        case "zip", "gz", "tar": ("doc.zipper", gray)
        default:
            if name.hasPrefix(".git") { ("arrow.triangle.branch", gray) }
            else if name.hasPrefix(".env") { ("gearshape", purple) }
            else if name.lowercased().hasPrefix("dockerfile") { ("shippingbox", Theme.blue) }
            else { ("doc", gray) }
        }
    }
}
