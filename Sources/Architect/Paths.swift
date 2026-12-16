import Foundation

/// Where the app keeps its data and sockets. ARCHITECT_HOME overrides it, so a test instance
/// (app, daemon and hooks) never touches the real one.
let supportDir: URL = {
    let url = ProcessInfo.processInfo.environment["ARCHITECT_HOME"].map { URL(fileURLWithPath: $0, isDirectory: true) }
        ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Architect", isDirectory: true)
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}()
