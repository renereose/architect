import Foundation

/// Calls `changed` on the main queue a moment after a file was written, replaced, moved or deleted.
/// Editors save by writing a new file and moving it over the old one, so a watch that stayed on the first file
/// descriptor would see nothing after the first save. Each change therefore starts the watch again on whatever is at
/// the path then, or on its folder while nothing is there.
final class FileWatch {
    private let path: String
    private let changed: () -> Void
    private var source: DispatchSourceFileSystemObject?
    private var pending: DispatchWorkItem?

    init(_ file: URL, changed: @escaping () -> Void) {
        path = file.path
        self.changed = changed
        arm()
    }

    deinit {
        source?.cancel()
        pending?.cancel()
    }

    private func arm() {
        source?.cancel()
        source = nil
        var fd = open(path, O_EVTONLY)
        let onFile = fd >= 0
        if !onFile { fd = open((path as NSString).deletingLastPathComponent, O_EVTONLY) }
        guard fd >= 0 else { return }
        // Not .attrib: reading the file may touch its access time, and the reload that follows would read it again.
        let s = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: onFile ? [.write, .extend, .delete, .rename, .link, .revoke] : .write, queue: .main)
        s.setEventHandler { [weak self] in self?.fired() }
        s.setCancelHandler { close(fd) }
        s.resume()
        source = s
    }

    /// One call for a burst of events: a save is often a write, a rename and a delete.
    private func fired() {
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.arm()
            self?.changed()
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: work)
    }
}
