import Foundation
import AppKit
import Observation

/// A published release, as far as the notice needs it.
struct Release: Equatable {
    var version: String      // "0.3.0", without the "v"
    var notes: String        // markdown
    var page: URL
    var zip: URL?            // the arm64 zip, if the release has one
    var zipName: String?
}

/// Pure parts of the update check: no network, no clock, no disk, so the self-test can run them.
enum UpdateRules {
    /// "v0.10.0" or "0.3" as numbers; nil when any part is not a whole number ("garbage", "1.x", "").
    static func numbers(_ tag: String) -> [Int]? {
        var t = Substring(tag.trimmingCharacters(in: .whitespaces))
        if t.first == "v" || t.first == "V" { t = t.dropFirst() }
        let parts = t.split(separator: ".", omittingEmptySubsequences: false)
        let ints = parts.compactMap { p in p.allSatisfy(\.isASCII) && p.allSatisfy(\.isNumber) && !p.isEmpty ? Int(p) : nil }
        return ints.count == parts.count && !ints.isEmpty ? ints : nil
    }

    /// True when `tag` is a newer version than `running`. Missing trailing parts count as 0 (0.3 equals 0.3.0).
    /// Text that is not a version is never newer.
    static func isNewer(_ tag: String, than running: String) -> Bool {
        guard var a = numbers(tag), var b = numbers(running) else { return false }
        let n = max(a.count, b.count)
        a += Array(repeating: 0, count: n - a.count); b += Array(repeating: 0, count: n - b.count)
        return a.lexicographicallyPrecedes(b) ? false : a != b
    }

    /// The release from GitHub's "latest release" answer. Nil for a draft, a prerelease, or an answer that is not one.
    static func parse(_ data: Data) -> Release? {
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              json["draft"] as? Bool != true, json["prerelease"] as? Bool != true,
              let tag = json["tag_name"] as? String, numbers(tag) != nil,
              let page = (json["html_url"] as? String).flatMap(URL.init(string:)) else { return nil }
        let assets = json["assets"] as? [[String: Any]] ?? []
        let zip = assets.first { a in
            let name = (a["name"] as? String ?? "").lowercased()
            return name.hasSuffix(".zip") && name.contains("arm64")
        }
        let url = (zip?["browser_download_url"] as? String).flatMap(URL.init(string:))
        return Release(version: tag.hasPrefix("v") || tag.hasPrefix("V") ? String(tag.dropFirst()) : tag,
                       notes: json["body"] as? String ?? "", page: page,
                       zip: url?.scheme == "https" ? url : nil, zipName: url == nil ? nil : zip?["name"] as? String)
    }

    /// Whether to tell the owner: newer than the running build, and not the version they skipped.
    /// A still newer version shows again.
    static func shouldShow(_ release: Release, running: String, skipped: String?) -> Bool {
        isNewer(release.version, than: running) && release.version != skipped
    }

    /// The automatic check runs when there has been none yet or the last was more than a day ago.
    static func isDue(last: Date?, now: Date) -> Bool {
        last.map { now.timeIntervalSince($0) > 86_400 } ?? true
    }
}

/// Looks for a newer release on GitHub and downloads it. Shows nothing by itself: `UpdateNotice` reads `state`.
@MainActor @Observable
final class Updates {
    static let shared = Updates()

    enum State: Equatable {
        case idle
        case checking
        case available(Release)
        case upToDate
        case failed(String)
        case downloading(Release, Double)
        case downloaded(Release, URL)
    }
    private(set) var state: State = .idle

    nonisolated static let endpoint = URL(string: "https://api.github.com/repos/renereose/architect/releases/latest")!
    private let defaults = UserDefaults.standard
    /// Nil for a build started with `swift run`: there is no version to compare.
    private let running = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
    private var started = false
    private var download: URLSessionDownloadTask?
    private var progress: NSKeyValueObservation?

    /// Registers the command and schedules the first check. Safe to call again.
    func start() {
        guard !started else { return }
        started = true
        CommandRegistry.shared.register(Command(id: "app.checkForUpdates", title: { "Check for Updates…" }, group: "Architect",
                                                run: { [weak self] in self?.check(manual: true) }, source: "updates"))
        // Test copies (ARCHITECT_HOME) and builds without a version never ask on their own.
        guard ProcessInfo.processInfo.environment["ARCHITECT_HOME"] == nil, running != nil else { return }
        Task {
            try? await Task.sleep(for: .seconds(10))
            if Preferences.shared[.generalCheckForUpdates], UpdateRules.isDue(last: defaults.object(forKey: "updates.last") as? Date, now: Date()) { check(manual: false) }
        }
    }

    /// Asks GitHub. A manual check always ends in a visible answer; an automatic one only when there is a new version.
    func check(manual: Bool) {
        if case .checking = state { return }
        if case .downloading = state { return }
        guard let running else {
            if manual { state = .failed("This build has no version number, so it cannot compare. Use the packaged app.") }
            return
        }
        let before = state
        if manual { state = .checking }
        Task {
            do {
                let release = try await fetch()
                defaults.set(Date(), forKey: "updates.last")
                if let release, UpdateRules.shouldShow(release, running: running, skipped: manual ? nil : defaults.string(forKey: "updates.skipped")) {
                    state = .available(release)
                } else if manual { state = .upToDate } else { state = before }
            } catch {
                if manual { state = .failed(Updates.words(error)) } else { state = before }
            }
        }
    }

    /// The latest release, or nil when it is a draft, a prerelease or unreadable. An unchanged answer (304) costs
    /// GitHub nothing and is read from the copy kept last time.
    private func fetch() async throws -> Release? {
        var request = URLRequest(url: Self.endpoint, timeoutInterval: 20)
        request.setValue("Architect", forHTTPHeaderField: "User-Agent")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let cached = defaults.data(forKey: "updates.body")
        if cached != nil, let tag = defaults.string(forKey: "updates.etag") { request.setValue(tag, forHTTPHeaderField: "If-None-Match") }
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        switch http.statusCode {
        case 304: return cached.flatMap(UpdateRules.parse)
        case 200:
            defaults.set(data, forKey: "updates.body")
            defaults.set(http.value(forHTTPHeaderField: "ETag"), forKey: "updates.etag")
            return UpdateRules.parse(data)
        case 403, 429: throw NSError(domain: "Updates", code: 1, userInfo: [NSLocalizedDescriptionKey: "GitHub is limiting requests from this network. Try again later."])
        case 404: return nil  // no release yet
        default: throw NSError(domain: "Updates", code: 2, userInfo: [NSLocalizedDescriptionKey: "GitHub answered with error \(http.statusCode)."])
        }
    }

    nonisolated static func words(_ error: Error) -> String {
        if let e = error as? URLError {
            switch e.code {
            case .notConnectedToInternet, .networkConnectionLost, .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed:
                return "Could not reach GitHub. Check your internet connection."
            case .timedOut: return "GitHub did not answer in time. Try again later."
            default: break
            }
        }
        return error.localizedDescription
    }

    func skip(_ release: Release) { defaults.set(release.version, forKey: "updates.skipped"); state = .idle }
    func later() { state = .idle }

    /// Fetches the arm64 zip to Downloads and reveals it; without one, opens the release page.
    func download(_ release: Release) {
        guard let url = release.zip, let name = release.zipName,
              let dir = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first else {
            NSWorkspace.shared.open(release.page); return
        }
        state = .downloading(release, 0)
        var request = URLRequest(url: url)
        request.setValue("Architect", forHTTPHeaderField: "User-Agent")
        let task = URLSession.shared.downloadTask(with: request) { [weak self] tmp, response, error in
            // The file is gone when this returns, so it is moved here, off the main actor.
            var result: Result<URL, Error> = .failure(error ?? URLError(.badServerResponse))
            if let tmp, (response as? HTTPURLResponse)?.statusCode == 200 {
                let dest = dir.appendingPathComponent((name as NSString).lastPathComponent)
                do { try? FileManager.default.removeItem(at: dest); try FileManager.default.moveItem(at: tmp, to: dest); result = .success(dest) }
                catch { result = .failure(error) }
            }
            Task { @MainActor in
                self?.progress = nil; self?.download = nil
                switch result {
                case .success(let dest):
                    self?.state = .downloaded(release, dest)
                    NSWorkspace.shared.activateFileViewerSelecting([dest])
                    // ponytail: no in-place install. Replacing the running app needs a signed and notarized build; until then the owner swaps it by hand.
                case .failure(let e): self?.state = .failed(Updates.words(e))
                }
            }
        }
        progress = task.progress.observe(\.fractionCompleted) { p, _ in
            Task { @MainActor in if case .downloading(let r, _) = Updates.shared.state { Updates.shared.state = .downloading(r, p.fractionCompleted) } }
        }
        download = task
        task.resume()
    }

    func dismiss() { state = .idle }
}
