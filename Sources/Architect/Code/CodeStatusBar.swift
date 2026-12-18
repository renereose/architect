import SwiftUI

/// The line under the editor: changed files on the left, cursor, indentation and language on the right. The last two are
/// menus, drawn as plain words so they read like the rest of the line.
struct CodeStatusBar: View {
    @ObservedObject var web: EditorWeb
    let path: String
    let changed: Int
    let unsaved: Bool

    var body: some View {
        HStack(spacing: Space.xl) {
            Label(changed == 0 ? "No changes" : "\(changed) changed", systemImage: "plusminus")
            if unsaved { Text("Unsaved, ⌘S to save").foregroundStyle(Theme.accent) }
            Spacer()
            Text(web.cursor)
            if !web.indent.isEmpty {
                Menu {
                    ForEach([2, 4, 8], id: \.self) { n in Button("Spaces: \(n)") { Task { await web.setIndent(path, spaces: true, size: n) } } }
                    Divider()
                    Button("Tabs") { Task { await web.setIndent(path, spaces: false, size: 4) } }
                } label: { Text(web.indent) }
                .fixedSize().help("Indentation of this file")
            }
            Menu {
                ForEach(web.languages, id: \.id) { l in Button(l.name) { Task { await web.setLanguage(path, l.id) } } }
            } label: { Text(web.languageName(web.language)) }
            .fixedSize().help("Language of this file")
        }
        .labelStyle(.titleAndIcon)
        .menuStyle(.button).buttonStyle(LinkStyle()).menuIndicator(.hidden)
        .font(.ui(.caption)).foregroundStyle(Theme.secondary).lineLimit(1)
        .padding(.horizontal, Space.l).frame(height: Height.status).background(Theme.window)
        .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
    }
}
