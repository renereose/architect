import Foundation

/// Receives Claude Code hook payloads and MCP tool calls (see McpServer) on a Unix socket: one connection per
/// event, JSON in. A hook payload comes wrapped as {"architect_terminal": id, "architect_hook": payload} (see
/// HookInstaller.command) and is handed on as the payload with "architect_terminal" added. Only a SessionStart hook
/// gets an answer written back, which its command prints into the agent's context. Closes as soon as it holds a
/// complete object, so `nc` returns at once instead of waiting for the peer.
final class HookServer: @unchecked Sendable {
    static let socketPath = supportDir.appendingPathComponent("hooks.sock").path
    static let maxBytes = 4_000_000
    /// Posted on the main queue with each hook payload as its user info, for Terminals.
    static let received = Notification.Name("ArchitectHookReceived")

    /// Added to every hook payload: the process that sent it and its ancestors, nearest first. The terminal a hook
    /// came from is the one whose shell is among them.
    static let pidsKey = "architect_pids"

    static func callers(of fd: Int32) -> [Int] {
        var pid: pid_t = 0, size = socklen_t(MemoryLayout<pid_t>.size)
        guard getsockopt(fd, SOL_LOCAL, LOCAL_PEERPID, &pid, &size) == 0 else { return [] }
        var out = [Int]()
        while pid > 1, out.count < 32 {
            out.append(Int(pid))
            var info = proc_bsdinfo()
            guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdinfo>.size)) > 0 else { break }
            pid = pid_t(info.pbi_ppid)
        }
        return out
    }

    private let path: String
    private let onEvent: @Sendable ([String: Any]) -> Data?
    private let lock = NSLock()
    private var stopped = false

    /// `onEvent` runs on a background queue. What it returns is written back before closing: nil for hooks,
    /// an answer for MCP tool calls.
    init(path: String = HookServer.socketPath, onEvent: @escaping @Sendable ([String: Any]) -> Data?) {
        self.path = path
        self.onEvent = onEvent
    }

    /// The process that already listens at `path`, if any: another copy of the app on the same data.
    static func owner(of path: String = socketPath) -> pid_t? {
        guard let fd = DaemonClient.connect(path: path) else { return nil }
        defer { close(fd) }
        var pid: pid_t = 0, size = socklen_t(MemoryLayout<pid_t>.size)
        return getsockopt(fd, SOL_LOCAL, LOCAL_PEERPID, &pid, &size) == 0 ? pid : nil
    }

    @discardableResult
    func start() -> Bool {
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        guard path.utf8.count < MemoryLayout.size(ofValue: addr.sun_path) else { return false }
        withUnsafeMutableBytes(of: &addr.sun_path) { dst in
            for (i, b) in path.utf8.enumerated() { dst[i] = b }
        }
        unlink(path)  // a stale file from a crashed run; main.swift does not get here while another copy listens
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)  // a child that kept it would look like a running app after we quit
        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard fd >= 0, bound == 0, chmod(path, 0o600) == 0, listen(fd, 32) == 0 else {
            if fd >= 0 { close(fd) }
            fputs("architect: hook server could not listen on \(path)\n", stderr)
            return false
        }
        Thread.detachNewThread { [self] in acceptLoop(fd) }
        return true
    }

    func stop() {
        lock.lock(); stopped = true; lock.unlock()
        if let fd = DaemonClient.connect(path: path) { close(fd) }  // wakes the accept loop, which waits without a timeout
    }

    private var isStopped: Bool { lock.lock(); defer { lock.unlock() }; return stopped }

    private func acceptLoop(_ fd: Int32) {
        while true {
            let conn = accept(fd, nil, nil)  // sleeps until an agent calls: no timer
            if isStopped { if conn >= 0 { close(conn) }; break }
            if conn >= 0 { DispatchQueue.global().async { [self] in handle(conn) } }
            else if errno != EINTR { usleep(100_000) }  // out of file descriptors: do not spin
        }
        close(fd)
        unlink(path)
    }

    private func handle(_ fd: Int32) {
        defer { close(fd) }
        var tv = timeval(tv_sec: 2, tv_usec: 0)  // a peer that stalls is dropped, never waited on
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        var data = Data(), buf = [UInt8](repeating: 0, count: 65536)
        while data.count <= Self.maxBytes {
            let n = read(fd, &buf, buf.count)
            if n < 0 && errno == EINTR { continue }
            if n > 0 { data.append(contentsOf: buf[0..<n]) }
            // ponytail: only tries to parse when the last byte is "}", so a half-sent object is not re-parsed per chunk
            if n <= 0 || data.last(where: { $0 != 10 && $0 != 13 && $0 != 32 }) == UInt8(ascii: "}") {
                if var obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                    if let hook = obj["architect_hook"] as? [String: Any] { obj = hook.merging(["architect_terminal": obj["architect_terminal"] ?? ""]) { $1 } }
                    // Looked up now: the hook's `nc` and the shell around it are gone once we close.
                    if obj["architect_mcp"] == nil { obj[Self.pidsKey] = Self.callers(of: fd) }
                    if let answer = onEvent(obj) { _ = Daemon.writeAll(fd, [UInt8](answer)) }
                    return
                }
                if n <= 0 { return }
            }
        }
    }
}
