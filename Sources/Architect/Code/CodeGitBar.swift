import SwiftUI

/// Under the tabs, for the open file when it differs from HEAD: compare with it, or go back to it.
/// While comparing, the bar says so and brings the normal editor back.
struct CodeGitBar: View {
    @EnvironmentObject private var code: CodeModel
    let path: String
    let root: String

    var body: some View {
        let name = (path as NSString).lastPathComponent
        HStack(spacing: Space.m) {
            if code.diffing == path {
                Image(systemName: "rectangle.split.2x1").foregroundStyle(Theme.accent)
                Text("\(name): HEAD on the left, your file on the right").foregroundStyle(Theme.primary).lineLimit(1)
                Spacer(minLength: 8)
                Button("Back to the editor") { code.endCompare() }.buttonStyle(ArchButton(primary: true))
            } else {
                Image(systemName: "plusminus").foregroundStyle(Theme.accent)
                Text("\(name) differs from HEAD").foregroundStyle(Theme.secondary).lineLimit(1)
                Spacer(minLength: 8)
                Button("Compare with HEAD") { Task { if let why = await code.compareWithHead(path, in: root) { CodeModel.tell(why) } } }
                Button("Revert file to HEAD…") { code.askRevertToHead(path, in: root) }
            }
        }
        .font(.ui(.body))
        .padding(.horizontal, Space.l).padding(.vertical, Space.s)
        .background(Theme.card)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.line).frame(height: 1) }
    }
}
