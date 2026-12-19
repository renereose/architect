import SwiftUI

/// The changelog's sections for the versions since the last one that ran here, or every version from
/// Help › What's New. Newest first.
struct WhatsNewView: View {
    @Bindable var whatsNew: WhatsNew
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.ui(.display, .semibold)).foregroundStyle(Theme.primary)
            Text(detail).font(.ui(.large)).foregroundStyle(Theme.secondary).padding(.top, Space.xs)
            ScrollView {
                VStack(alignment: .leading, spacing: Space.xxl) {
                    ForEach(whatsNew.entries, id: \.version) { version($0) }
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, Space.l)
            }
            .padding(.top, Space.l)
            HStack {
                Link("Full changelog", destination: URL(string: "https://github.com/renereose/architect/blob/main/CHANGELOG.md")!)
                    .font(.ui(.body))
                Spacer()
                Button("Continue") { dismiss() }.buttonStyle(ArchButton(primary: true)).keyboardShortcut(.defaultAction)
            }
            .padding(.top, Space.l)
        }
        .padding(Space.xxl)
        .frame(width: 620, height: 520)
        .background(Theme.bg)
    }

    private var title: String {
        if whatsNew.afterUpdate, let running = whatsNew.running { return "What's new in Architect \(running)" }
        return "What's new in Architect"
    }

    private var detail: String {
        if !whatsNew.afterUpdate { return "Every version so far, newest first." }
        return whatsNew.entries.count > 1 ? "Changes in the \(whatsNew.entries.count) versions since you last opened Architect." : "Changes since the version you had before."
    }

    private func version(_ e: WhatsNewRules.Entry) -> some View {
        VStack(alignment: .leading, spacing: Space.s) {
            HStack(alignment: .firstTextBaseline, spacing: Space.m) {
                Text(e.version).font(.ui(.title, .semibold)).foregroundStyle(Theme.primary)
                if !e.date.isEmpty { Text(e.date).font(.ui(.caption)).foregroundStyle(Theme.secondary) }
            }
            ForEach(Array(e.blocks.enumerated()), id: \.offset) { _, block in
                switch block {
                case .heading(let t):
                    Text(markdown(t)).font(.ui(.large, .semibold)).foregroundStyle(Theme.primary).padding(.top, Space.xs)
                case .bullet(let t):
                    HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                        Text("•").foregroundStyle(Theme.secondary)
                        Text(markdown(t)).foregroundStyle(Theme.primary).fixedSize(horizontal: false, vertical: true)
                    }
                    .font(.ui(.body))
                case .paragraph(let t):
                    Text(markdown(t)).font(.ui(.body)).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .textSelection(.enabled)
    }

    private func markdown(_ s: String) -> AttributedString {
        (try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(s)
    }
}
