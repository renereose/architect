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
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text("Browse Plugins").font(.ui(.title, .semibold)).foregroundStyle(Theme.primary)
                    Text("The public list in Architect's repository. Anyone can propose an entry, so look at each plugin in the review before installing it.")
                        .font(.ui(.body)).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
                }
                .padding(Space.xl)
                ScrollView {
                    VStack(alignment: .leading, spacing: Space.m) {
                        if index == nil, problem == nil { ProgressView().controlSize(.small).frame(maxWidth: .infinity).padding(Space.xl) }
                        if let problem { Text(verbatim: problem).font(.ui(.body)).foregroundStyle(Theme.error).fixedSize(horizontal: false, vertical: true) }
                        ForEach(index?.entries ?? []) { row($0) }
                        if let skipped = index?.skipped, skipped > 0 {
                            Text("\(skipped) \(skipped == 1 ? "entry was" : "entries were") left out: a field was missing or not usable.")
                                .font(.ui(.caption)).foregroundStyle(Theme.secondary)
                        }
                    }
                    .padding(.horizontal, Space.xl).padding(.bottom, Space.xl)
                }
                HStack {
                    Spacer()
                    Button("Close") { dismiss() }.buttonStyle(ArchButton()).keyboardShortcut(.cancelAction)
                }
                .padding(Space.l).background(Theme.window)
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
        HStack(alignment: .top, spacing: Space.l) {
            VStack(alignment: .leading, spacing: Space.xs) {
                HStack(spacing: Space.s) {
                    Text(verbatim: e.name).font(.ui(.large, .semibold)).foregroundStyle(Theme.primary)
                    Text(verbatim: e.tag).font(.ui(.tiny, .medium)).foregroundStyle(Theme.secondary)
                        .padding(.horizontal, Space.s).frame(height: 16).background(Capsule().fill(Theme.inset))
                }
                Text(verbatim: e.description).font(.ui(.body)).foregroundStyle(Theme.terminalText).fixedSize(horizontal: false, vertical: true)
                Text(verbatim: e.repository + (e.path.map { " · " + $0 } ?? "")).font(.mono(.caption))
                    .foregroundStyle(Theme.secondary).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
            }
            Spacer(minLength: 0)
            if manager.installed(e.name) != nil {
                Text("Installed").font(.ui(.body)).foregroundStyle(Theme.secondary)
            } else {
                if busy == e.name { ProgressView().controlSize(.small) }
                Button("Install…") { install(e) }.buttonStyle(ArchButton(primary: true)).disabled(busy != nil)
            }
        }
        .padding(Space.l)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Radius.m))
        .overlay(RoundedRectangle(cornerRadius: Radius.m).strokeBorder(Theme.line, lineWidth: 1))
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
