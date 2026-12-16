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

/// Moves a file that can't be read out of the way, because the next save would write over it.
/// Never replaces one that was put aside earlier. Returns where it went.
@discardableResult
func setAside(_ file: URL) -> URL? {
    var aside = file.appendingPathExtension("broken"), n = 2
    while FileManager.default.fileExists(atPath: aside.path) { aside = file.appendingPathExtension("broken-\(n)"); n += 1 }
    return (try? FileManager.default.moveItem(at: file, to: aside)) == nil ? nil : aside
}
