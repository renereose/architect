import SwiftUI

/// The line under the editor: changed files on the left, cursor and language on the right.
struct CodeStatusBar: View {
    @ObservedObject var web: EditorWeb
    let changed: Int
    let unsaved: Bool

    var body: some View {
        HStack(spacing: 16) {
            Label(changed == 0 ? "No changes" : "\(changed) changed", systemImage: "plusminus")
            if unsaved { Text("Unsaved, ⌘S to save").foregroundStyle(Theme.accent) }
            Spacer()
            Text(web.cursor)
            Text(web.language)
        }
        .labelStyle(.titleAndIcon)
        .font(.system(size: 11)).foregroundStyle(Theme.secondary).lineLimit(1)
        .padding(.horizontal, 14).frame(height: 26).background(Theme.window)
        .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
    }
}
