import SwiftUI

/// Settings › Plugins › Browse: the public list of plugins, loaded when this opens and not before. Installing one
/// downloads it and shows the same review as an install from a Git URL. What the list says is shown as plain text.
struct PluginBrowseSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var index: PluginIndex?
    @State private var problem: String?
    @State private var busy: String?
    @State private var review: PluginReview?
    private var manager: PluginManager { .shared }

    var body: some View {
        if let review {
            PluginReviewSheet(review: review) { dismiss() }
        } else {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Browse Plugins").font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.primary)
                    Text("The public list in Architect's repository. Anyone can propose an entry, so look at each plugin in the review before installing it.")
                        .font(.system(size: 12)).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
                }
                .padding(16)
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        if index == nil, problem == nil { ProgressView().controlSize(.small).frame(maxWidth: .infinity).padding(20) }
                        if let problem { Text(verbatim: problem).font(.system(size: 12)).foregroundStyle(Theme.error).fixedSize(horizontal: false, vertical: true) }
                        ForEach(index?.entries ?? []) { row($0) }
                        if let skipped = index?.skipped, skipped > 0 {
                            Text("\(skipped) \(skipped == 1 ? "entry was" : "entries were") left out: a field was missing or not usable.")
                                .font(.system(size: 11)).foregroundStyle(Theme.secondary)
                        }
                    }
                    .padding(.horizontal, 16).padding(.bottom, 16)
                }
                HStack {
                    Spacer()
                    Button("Close") { dismiss() }.buttonStyle(ArchButton()).keyboardShortcut(.cancelAction)
                }
                .padding(12).background(Theme.window)
            }
            .frame(width: 600, height: 520)
            .background(Theme.bg)
            .task {
                switch await PluginIndex.fetch() {
                case .success(let i): index = i
                case .failure(let e): problem = e.description
                }
            }
        }
    }

    private func row(_ e: PluginIndex.Entry) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(verbatim: e.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.primary)
                    Text(verbatim: e.tag).font(.system(size: 10.5, weight: .medium)).foregroundStyle(Theme.secondary)
                        .padding(.horizontal, 6).frame(height: 16).background(Capsule().fill(Theme.inset))
                }
                Text(verbatim: e.description).font(.system(size: 12)).foregroundStyle(Theme.terminalText).fixedSize(horizontal: false, vertical: true)
                Text(verbatim: e.repository + (e.path.map { " · " + $0 } ?? "")).font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(Theme.secondary).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
            }
            Spacer(minLength: 0)
            if manager.installed(e.name) != nil {
                Text("Installed").font(.system(size: 12)).foregroundStyle(Theme.secondary)
            } else {
                if busy == e.name { ProgressView().controlSize(.small) }
                Button("Install…") { install(e) }.buttonStyle(ArchButton(primary: true)).disabled(busy != nil)
            }
        }
        .padding(12)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.line, lineWidth: 1))
    }

    private func install(_ e: PluginIndex.Entry) {
        busy = e.name
        problem = nil
        Task {
            switch await manager.prepareInstall(e.repository, path: e.path) {
            case .success(let r): review = r
            case .failure(let err): problem = "\(e.name): \(err.description)"
            }
            busy = nil
        }
    }
}
