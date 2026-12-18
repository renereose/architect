import SwiftUI

/// The line under the editor: changed files on the left, cursor, indentation and language on the right. The last two are menus.
struct CodeStatusBar: View {
    @ObservedObject var web: EditorWeb
    let path: String
    let changed: Int
    let unsaved: Bool

    var body: some View {
        HStack(spacing: 16) {
            Label(changed == 0 ? "No changes" : "\(changed) changed", systemImage: "plusminus")
            if unsaved { Text("Unsaved, ⌘S to save").foregroundStyle(Theme.accent) }
            Spacer()
            Text(web.cursor)
            if !web.indent.isEmpty {
                Menu(web.indent) {
                    ForEach([2, 4, 8], id: \.self) { n in Button("Spaces: \(n)") { Task { await web.setIndent(path, spaces: true, size: n) } } }
                    Divider()
                    Button("Tabs") { Task { await web.setIndent(path, spaces: false, size: 4) } }
                }
                .help("Indentation of this file")
            }
            Menu(web.languageName(web.language)) {
                ForEach(web.languages, id: \.id) { l in Button(l.name) { Task { await web.setLanguage(path, l.id) } } }
            }
            .help("Language of this file")
        }
        .labelStyle(.titleAndIcon)
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize(horizontal: true, vertical: false)
        .font(.system(size: 11)).foregroundStyle(Theme.secondary).lineLimit(1)
        .padding(.horizontal, 14).frame(height: 26).background(Theme.window)
        .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
    }
}
