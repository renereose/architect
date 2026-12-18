import SwiftUI

/// A quiet card at the top of the main window: a new version, or the answer to "Check for Updates…".
struct UpdateNotice: View {
    @Bindable var updates: Updates
    @State private var notesOpen = false

    var body: some View {
        switch updates.state {
        case .idle: EmptyView()
        case .checking: card { Text("Checking for updates…") }
        case .upToDate: card { Text("You're up to date."); Spacer(); Button("OK") { updates.dismiss() } }
        case .failed(let why): card { Text(why).foregroundStyle(Theme.error); Spacer(); Button("OK") { updates.dismiss() } }
        case .available(let r):
            card {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Architect \(r.version) is available").font(.system(size: 13, weight: .semibold))
                        Spacer()
                        Button("Download") { updates.download(r) }.buttonStyle(ArchButton(primary: true))
                        Button("Skip This Version") { updates.skip(r) }
                        Button("Later") { updates.later() }
                    }
                    if !r.notes.isEmpty {
                        DisclosureGroup("What's new", isExpanded: $notesOpen) {
                            ScrollView {
                                // ponytail: inline markdown only (bold, links, code); headings and lists show as plain lines.
                                Text((try? AttributedString(markdown: r.notes, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(r.notes))
                                    .font(.system(size: 12)).foregroundStyle(Theme.secondary)
                                    .frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
                            }.frame(maxHeight: 160)
                        }.font(.system(size: 12))
                    }
                }
            }
        case .downloading(let r, let fraction):
            card { Text("Downloading Architect \(r.version)…"); ProgressView(value: fraction).frame(maxWidth: 200); Spacer() }
        case .downloaded(let r, let file):
            card {
                Text("Architect \(r.version) is in Downloads (\(file.lastPathComponent)). To switch: choose Quit and Stop All Terminals, replace Architect in Applications with the new one, then open it.")
                Spacer(); Button("OK") { updates.dismiss() }
            }
        }
    }

    private func card<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        HStack(spacing: 10) { content() }
            .font(.system(size: 12)).foregroundStyle(Theme.primary).buttonStyle(ArchButton())
            .padding(10).background(Theme.card, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.line))
            .padding(10)
    }
}
