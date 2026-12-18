import SwiftUI

/// A file's icon by type, as code editors show it in trees and tabs.
struct FileIcon: View {
    let name: String
    var folder = false
    var open = false

    /// An SF Symbol and its colour: a palette slot's name ("green") or "#RRGGBB".
    struct Look: Equatable {
        let symbol: String
        let color: String
        init(_ symbol: String, _ color: String) { self.symbol = symbol; self.color = color }

        var swiftColor: Color {
            if let slot = Palette.Slot(rawValue: color) { return Color(hex: Theme.palette[slot]) }
            return Self.hex(color).map { Color(hex: $0) } ?? Theme.secondary
        }

        static func hex(_ s: String) -> UInt32? {
            s.count == 7 && s.hasPrefix("#") ? UInt32(s.dropFirst(), radix: 16) : nil
        }
    }

    var body: some View {
        let look = folder ? Look(open ? "folder" : "folder.fill", "secondary") : Self.look(name, plugins: PluginManager.shared.icons)
        Image(systemName: look.symbol).font(.system(size: 11)).foregroundStyle(look.swiftColor).frame(width: 16)
    }

    /// Plugins first (see Plugins/), then the built-in table. A key is compared with the whole file name, then with its
    /// extension, both ignoring case.
    static func look(_ name: String, plugins: [String: Look] = [:]) -> Look {
        let lower = name.lowercased(), ext = (lower as NSString).pathExtension
        if let l = plugins[lower] ?? (ext.isEmpty ? nil : plugins[ext]) ?? builtIn[ext] { return l }
        if lower.hasPrefix(".git") { return Look("arrow.triangle.branch", "secondary") }
        if lower.hasPrefix(".env") { return Look("gearshape", "purple") }
        if lower.hasPrefix("dockerfile") { return Look("shippingbox", "blue") }
        return Look("doc", "secondary")
    }

    /// By extension. Plugins add to it through `icons.json`.
    static let builtIn: [String: Look] = {
        let code = "chevron.left.forwardslash.chevron.right"
        let groups: [([String], Look)] = [
            (["swift"], Look("swift", "orange")),
            (["ts", "tsx", "mts", "cts"], Look(code, "blue")),
            (["js", "jsx", "mjs", "cjs"], Look(code, "yellow")),
            (["py", "rb", "go", "rs", "java", "kt", "c", "h", "cpp", "cs", "php"], Look(code, "teal")),
            (["html", "xml", "vue", "svelte"], Look(code, "orange")),
            (["css", "scss", "less"], Look("number", "blue")),
            (["json", "jsonc"], Look("curlybraces", "yellow")),
            (["yml", "yaml", "toml", "ini", "env", "plist", "conf"], Look("gearshape", "purple")),
            (["md", "mdx", "txt", "rst"], Look("text.alignleft", "blue")),
            (["png", "jpg", "jpeg", "gif", "webp", "svg", "ico", "heic"], Look("photo", "green")),
            (["sh", "zsh", "bash", "fish"], Look("terminal", "green")),
            (["sql", "db", "sqlite"], Look("cylinder", "purple")),
            (["lock", "resolved"], Look("lock", "secondary")),
            (["pdf"], Look("doc.richtext", "error")),
            (["zip", "gz", "tar"], Look("doc.zipper", "secondary")),
        ]
        return Dictionary(groups.flatMap { exts, look in exts.map { ($0, look) } }, uniquingKeysWith: { a, _ in a })
    }()
}
