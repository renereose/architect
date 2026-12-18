import SwiftUI

/// Install from a Git URL: the address, then the downloaded plugin for review. Nothing is installed, and nothing in
/// it runs, until the owner agrees in the review.
struct PluginInstallSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var url = ""
    @State private var busy = false
    @State private var problem: String?
    @State private var review: PluginReview?

    var body: some View {
        if let review {
            PluginReviewSheet(review: review) { dismiss() }
        } else {
            VStack(alignment: .leading, spacing: 12) {
                Text("Install a Plugin from Git").font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.primary)
                Text("The address of a Git repository with a plugin.json at its top, like https://github.com/owner/repo.git or git@github.com:owner/repo.git. It is downloaded and shown to you first.")
                    .font(.system(size: 12)).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
                TextField("https://github.com/owner/repo.git", text: $url).archField().onSubmit(fetch).disabled(busy)
                if let problem { Text(problem).font(.system(size: 12)).foregroundStyle(Theme.error).fixedSize(horizontal: false, vertical: true) }
                HStack {
                    Spacer()
                    if busy { ProgressView().controlSize(.small) }
                    Button("Cancel") { dismiss() }.buttonStyle(ArchButton()).keyboardShortcut(.cancelAction)
                    Button("Download", action: fetch).buttonStyle(ArchButton(primary: true)).disabled(busy || url.isEmpty)
                }
            }
            .padding(20).frame(width: 560).background(Theme.bg)
        }
    }

    private func fetch() {
        busy = true
        problem = nil
        Task {
            switch await PluginManager.shared.prepareInstall(url) {
            case .success(let r): review = r
            case .failure(let e): problem = e.description
            }
            busy = false
        }
    }
}
