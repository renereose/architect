import Foundation
import Darwin

struct SessionInfo: Decodable, Identifiable, Equatable {
    let id: String, project: String, cwd: String, title: String, pid: Int
    let topic: String?
    /// Nil from an older daemon, which does not send them (see the protocol in Daemon.swift).
    let name: String?, dir: String?, busy: Bool?
    /// Claude Code says it works, or shows a dialog that waits for an answer. Nil from an older daemon.
    var working: Bool? = nil, asking: Bool? = nil
}

/// Client side of the protocol documented in Daemon.swift. All calls here block; call them off the main actor
/// (except `Attached.send/resize`, which write a small frame).
enum DaemonClient {
    static func connect(path: String = Daemon.socketPath) -> Int32? {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &addr.sun_path) { buf in
            _ = path.withCString { strlcpy(buf.baseAddress!.assumingMemoryBound(to: CChar.self), $0, buf.count) }
        }
        let rc = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard rc == 0 else { close(fd); return nil }
        var one: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, 4)
        var tv = timeval(tv_sec: 2, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        return fd
    }

    /// Connects, or starts `Architect --daemon` detached and retries for ~3 s.
    @discardableResult
    static func ensureRunning() -> Bool {
        if let fd = connect() { close(fd); return true }
        guard let exe = Bundle.main.executablePath else { return false }
        let support = (Daemon.socketPath as NSString).deletingLastPathComponent
        try? FileManager.default.createDirectory(atPath: support, withIntermediateDirectories: true)
        let log = support + "/daemon.log"
        if !FileManager.default.fileExists(atPath: log) { FileManager.default.createFile(atPath: log, contents: nil) }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = ["--daemon"]
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = FileHandle.nullDevice
        if let h = FileHandle(forWritingAtPath: log) { h.seekToEndOfFile(); p.standardError = h }
        guard (try? p.run()) != nil else { return false }
        for _ in 0..<30 {
            usleep(100_000)
            if let fd = connect() { close(fd); return true }
        }
        return false
    }

    /// The program file of the daemon that answers. It follows the app when that is renamed or moved to the Trash.
    /// Empty when the file was deleted; nil without a daemon.
    static func program() -> String? {
        guard let fd = connect() else { return nil }
        defer { close(fd) }
        var pid: pid_t = 0, size = socklen_t(MemoryLayout<pid_t>.size), path = [CChar](repeating: 0, count: 4096)
        guard getsockopt(fd, SOL_LOCAL, LOCAL_PEERPID, &pid, &size) == 0, pid > 0 else { return nil }
        return proc_pidpath(pid, &path, 4096) > 0 ? String(cString: path) : ""
    }

    /// The daemon outlives an update, and macOS asks for whatever programs in its terminals want (photos, folders) in
    /// the name of the app it was started from. One that runs from another copy of the app than this is replaced if it
    /// has no terminals. If it has, it stays, and this gives the name of its copy.
    static func replaceOutdated() -> String? {
        guard let exe = Bundle.main.executablePath?.realPath, let theirs = program(), theirs.realPath != exe,
              let sessions = list() else { return nil }
        if sessions.isEmpty {
            quit()
            ensureRunning()
            return nil
        }
        let app = theirs.split(separator: "/").last { $0.hasSuffix(".app") }
        return app.map { String($0.dropLast(4)) } ?? "Architect"
    }

    /// One request line, reply read until the daemon closes.
    private static func request(_ req: [String: Any]) -> [UInt8]? {
        guard let fd = connect(), let body = try? JSONSerialization.data(withJSONObject: req) else { return nil }
        defer { close(fd) }
        guard Daemon.writeAll(fd, [UInt8](body) + [10]) else { return nil }
        var out = [UInt8](), buf = [UInt8](repeating: 0, count: 65536)
        while true {
            let n = read(fd, &buf, buf.count)
            if n > 0 { out += buf[0..<n] } else if n < 0 && errno == EINTR { continue } else { return n == 0 ? out : nil }
        }
    }

    static func list() -> [SessionInfo]? {
        guard let reply = request(["op": "list"]) else { return nil }
        return try? JSONDecoder().decode([SessionInfo].self, from: Data(reply))
    }

    static func kill(_ id: String) { _ = request(["op": "kill", "id": id]) }

    /// False when the daemon did not take it: an older one closes without a reply.
    @discardableResult
    static func rename(_ id: String, _ name: String) -> Bool { request(["op": "rename", "id": id, "name": name])?.isEmpty == false }

    /// How a session of a project starts (shell, its arguments, added environment), from the settings with the
    /// project's own overrides. Sent with every attach; the daemon reads it only when it creates the session.
    @MainActor static func launch(project root: String) -> [String: Any] {
        let p = Preferences.shared
        var launch: [String: Any] = ["args": p[.terminalShellArgs, project: root]]
        let shell = p[.terminalShell, project: root]
        if !shell.isEmpty { launch["shell"] = shell }
        let env = p[.terminalEnv, project: root]
        if !env.isEmpty { launch["env"] = env }
        return launch
    }

    /// Stops the daemon and every terminal in it. Does nothing if none is running.
    static func quit() { _ = request(["op": "quit"]) }
}

/// A live `attach` connection: a background thread reads PTY bytes, writes are framed.
final class Attached: @unchecked Sendable {
    private let fd: Int32
    private let lock = NSLock()
    private var closed = false

    /// The attach request. `launch` (see `DaemonClient.launch`) adds its fields; without it the request is as it
    /// always was, and the daemon starts the login shell.
    static func request(id: String, project: String, cwd: String, cols: Int, rows: Int, launch: [String: Any] = [:]) -> [String: Any] {
        launch.merging(["op": "attach", "id": id, "project": project, "cwd": cwd, "cols": cols, "rows": rows]) { $1 }
    }

    /// `onData` and `onClose` are called on the reader thread.
    init?(id: String, project: String, cwd: String, cols: Int, rows: Int, launch: [String: Any] = [:],
          onData: @escaping ([UInt8]) -> Void, onClose: @escaping () -> Void) {
        guard let fd = DaemonClient.connect() ?? (DaemonClient.ensureRunning() ? DaemonClient.connect() : nil) else { return nil }
        let req = Self.request(id: id, project: project, cwd: cwd, cols: cols, rows: rows, launch: launch)
        guard let body = try? JSONSerialization.data(withJSONObject: req), Daemon.writeAll(fd, [UInt8](body) + [10]) else {
            Darwin.close(fd); return nil
        }
        var none = timeval()  // the stream may be quiet for a long time: no read timeout
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &none, socklen_t(MemoryLayout<timeval>.size))
        self.fd = fd
        Thread.detachNewThread { [self] in
            var buf = [UInt8](repeating: 0, count: 65536)
            while true {
                let n = read(fd, &buf, buf.count)
                if n > 0 { onData(Array(buf[0..<n])) } else if n < 0 && errno == EINTR { continue } else { break }
            }
            lock.lock(); closed = true; Darwin.close(fd); lock.unlock()
            onClose()
        }
    }

    private func frame(_ type: UInt8, _ payload: [UInt8]) {
        let n = UInt32(payload.count)
        let bytes = [type, UInt8(n >> 24), UInt8(n >> 16 & 0xFF), UInt8(n >> 8 & 0xFF), UInt8(n & 0xFF)] + payload
        lock.lock(); defer { lock.unlock() }
        if !closed { _ = Daemon.writeAll(fd, bytes) }
    }

    func send(_ bytes: ArraySlice<UInt8>) {
        var rest = bytes
        while !rest.isEmpty {  // stay far below the daemon's 1 MB frame limit
            frame(0, Array(rest.prefix(60_000)))
            rest = rest.dropFirst(60_000)
        }
    }

    func resize(cols: Int, rows: Int) {
        let c = UInt16(clamping: cols), r = UInt16(clamping: rows)
        frame(1, [UInt8(c >> 8), UInt8(c & 0xFF), UInt8(r >> 8), UInt8(r & 0xFF)])
    }

    /// Wakes the reader thread, which closes the fd.
    func close() {
        lock.lock(); defer { lock.unlock() }
        if !closed { shutdown(fd, SHUT_RDWR) }
    }
}
