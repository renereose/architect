import SwiftUI

/// The state of the search panel: what is typed, the options and the latest results. A new query stops the one
/// still running, and only the newest one ever shows.
@MainActor
final class CodeSearchModel: ObservableObject {
    @Published var query = ""
    @Published var caseSensitive = false
    @Published var regex = false
    @Published private(set) var result = SearchResult()
    @Published private(set) var running = false
    @Published var picked = 0  // index into `result.hits`
    private var task: Task<Void, Never>?

    /// Searches `root` after a short pause for more typing. An empty query clears the results.
    func start(in root: String) {
        task?.cancel()
        picked = 0
        guard !query.isEmpty else { result = SearchResult(); running = false; return }
        running = true
        let (q, cs, re) = (query, caseSensitive, regex)
        task = Task {
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            let job = GrepJob()
            let r = await withTaskCancellationHandler {
                await Task.detached { CodeSearch.run(q, in: root, caseSensitive: cs, regex: re, job: job) }.value
            } onCancel: { job.cancel() }
            guard !Task.isCancelled else { return }
            result = r
            running = false
        }
    }

    func move(_ by: Int) { picked = min(max(picked + by, 0), max(result.hits.count - 1, 0)) }
}
