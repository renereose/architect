import Foundation
import SwiftTerm
import Darwin

/// Background process (`Architect --daemon`) that owns every terminal session, so sessions
/// survive quitting the app. The app talks to it over a Unix stream socket.
///
/// PROTOCOL (the contract between this file and DaemonClient.swift)
///
/// Socket: ~/Library/Application Support/Architect/daemon.sock
///
/// Every connection starts with ONE line of JSON from the client, ended by "\n":
///
///   {"op":"list"}
///       Reply: one JSON line, then close.
///       [{"id":"…","project":"…","cwd":"…","title":"zsh","pid":123,"topic":"…","name":"…","dir":"…","busy":false,"working":false,"asking":false}]
///       `title` is the name of the foreground process in that terminal (zsh, npm, claude…).
///       `topic` is the last window title a program set in it (OSC 0 or 2), without leading symbols such as
///       Claude Code's animated glyph. Left out until there is one.
///       Added later, so an older daemon leaves them out (the app then goes by `title` and `cwd`):
///       `name` is what the owner named the terminal (see "rename"), left out while it has none.
///       `dir` is the shell's current folder, which follows `cd` whether or not the shell reports it.
///       `busy` is true while a program other than the shell is in front.
///       `working` is true while Claude Code says in its window title that it works (see `Daemon.working`).
///       `asking` says Claude Code shows one of its dialogs (folder trust, permission), which its hooks do not all
///       report (see `PromptScanner`). Cleared by keyboard input and when Claude starts working.
///
///   {"op":"kill","id":"…"}
///       Ends the session (SIGHUP to its process group). Reply: "{}\n", then close.
///
///   {"op":"quit"}
///       Stops the daemon. Every terminal closes with it, so the kernel hangs up (SIGHUP) whatever runs in them.
///       Reply: "{}\n", then close.
///
///   {"op":"rename","id":"…","name":"…"}
///       Names the session; an empty name gives it back its automatic one. Reply: "{}\n", then close.
///       An older daemon closes without a reply, and the name lasts only as long as the app.
///
///   {"op":"attach","id":"…","project":"…","cwd":"…","cols":80,"rows":24,"shell":"…","args":["-l"],"env":{"K":"V"}}
///       Creates the session if `id` is unknown: `shell` with `args` in `cwd`, TERM=xterm-256color,
///       TERM_PROGRAM=Architect, the daemon's own environment plus `env`, and ARCHITECT_TERMINAL_ID=`id` (hooks send
///       it along, see HookInstaller). `project` and `cwd` are stored and echoed back by `list`.
///       `shell`, `args` and `env` are optional, each on its own, and only read when the session is created: missing
///       (an older app), empty or of the wrong type, they are the user's login shell ($SHELL, else /bin/zsh), ["-l"]
///       and nothing added. An older daemon ignores them. A shell given without a folder is looked up in PATH.
///       The connection then becomes a stream:
///         daemon -> client: raw PTY bytes. First a replay of the last <= 256 KB of output,
///             then live output. After the replay the daemon sends SIGWINCH to the foreground
///             process group so full-screen programs redraw. The daemon closes the connection
///             when the shell exits.
///         client -> daemon: frames of [type: UInt8][length: UInt32 big-endian][payload]
///             type 0 = keyboard input, payload is the bytes
///             type 1 = resize, payload is cols UInt16 BE + rows UInt16 BE
///       Several clients may attach to one session; all get the output.
///
/// The daemon calls setsid() at start and ignores SIGHUP and SIGPIPE. If another daemon already
/// answers on the socket it exits; a stale socket file is replaced.
enum Daemon {
    static let socketPath = supportDir.appendingPathComponent("daemon.sock").path

    static let lock = NSLock()
    nonisolated(unsafe) static var sessions: [String: Session] = [:]

    static func run() -> Never {
        setsid()
        signal(SIGHUP, SIG_IGN)
        signal(SIGPIPE, SIG_IGN)
        let path = socketPath
        try? FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &addr.sun_path) { buf in
            _ = path.withCString { strlcpy(buf.baseAddress!.assumingMemoryBound(to: CChar.self), $0, buf.count) }
        }
        func sockAddr<T>(_ body: (UnsafePointer<sockaddr>, socklen_t) -> T) -> T {
            withUnsafePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { body($0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
        }
        // Another daemon already answering? Then leave. Otherwise replace the stale file.
        let probe = socket(AF_UNIX, SOCK_STREAM, 0)
        if sockAddr({ connect(probe, $0, $1) }) == 0 { exit(0) }
        close(probe)
        unlink(path)
        let srv = socket(AF_UNIX, SOCK_STREAM, 0)
        guard sockAddr({ bind(srv, $0, $1) }) == 0, listen(srv, 16) == 0 else { exit(1) }
        chmod(path, 0o600)  // whoever can connect gets a shell as this user
        while true {
            let fd = accept(srv, nil, nil)
            if fd < 0 { continue }
            var one: Int32 = 1
            setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, 4)
            var tv = timeval(tv_sec: 2, tv_usec: 0)  // a stuck client can delay output by at most this long
            setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
            Thread.detachNewThread { handle(fd) }
        }
    }

    static func writeAll(_ fd: Int32, _ bytes: [UInt8]) -> Bool {
        var off = 0
        while off < bytes.count {
            let n = bytes[off...].withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
            if n > 0 { off += n } else if n < 0 && errno == EINTR { continue } else { return false }
        }
        return true
    }

    static func readExactly(_ fd: Int32, _ count: Int) -> [UInt8]? {
        var out = [UInt8](repeating: 0, count: count)
        var off = 0
        while off < count {
            let n = out[off...].withUnsafeMutableBytes { read(fd, $0.baseAddress, $0.count) }
            if n > 0 { off += n } else if n < 0 && errno == EINTR { continue } else { return nil }
        }
        return out
    }

    static func handle(_ fd: Int32) {
        // First line: JSON request.
        var line = [UInt8]()
        var b: UInt8 = 0
        while line.count < 65536 {
            let n = read(fd, &b, 1)
            if n < 0 && errno == EINTR { continue }
            if n <= 0 || b == 10 { break }
            line.append(b)
        }
        guard let req = (try? JSONSerialization.jsonObject(with: Data(line))) as? [String: Any],
              let op = req["op"] as? String else { close(fd); return }
        let id = req["id"] as? String ?? ""
        switch op {
        case "list":
            lock.lock()
            let all = sessions.values.sorted { $0.created < $1.created }.map { (s: $0, topic: $0.topic, name: $0.name, spinning: $0.spinning, asking: $0.asking) }  // stable order for the sidebar
            lock.unlock()
            let arr = all.map { s, topic, name, spinning, asking -> [String: Any] in
                let front = s.foreground(), claude = front.title == "claude"
                var d: [String: Any] = ["id": s.id, "project": s.project, "cwd": s.cwd, "title": front.title, "pid": Int(s.proc.shellPid),
                                        "busy": front.busy, "working": claude && spinning, "asking": claude && asking]
                if let topic { d["topic"] = topic }
                if let name { d["name"] = name }
                if let dir = s.dir() { d["dir"] = dir }
                return d
            }
            let data = (try? JSONSerialization.data(withJSONObject: arr)) ?? Data("[]".utf8)
            _ = writeAll(fd, [UInt8](data) + [10])
            close(fd)
        case "kill":
            lock.lock(); let s = sessions.removeValue(forKey: id); lock.unlock()
            s?.kill()
            _ = writeAll(fd, Array("{}\n".utf8))
            close(fd)
        case "rename":
            let name = (req["name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            lock.lock(); sessions[id]?.name = name.isEmpty ? nil : name; lock.unlock()
            _ = writeAll(fd, Array("{}\n".utf8))
            close(fd)
        case "quit":
            unlink(socketPath)
            _ = writeAll(fd, Array("{}\n".utf8))
            exit(0)
        case "attach":
            let cols = req["cols"] as? Int ?? 80, rows = req["rows"] as? Int ?? 24
            lock.lock()
            var s = sessions[id]
            if s == nil {
                s = Session(id: id, project: req["project"] as? String ?? "", cwd: req["cwd"] as? String ?? NSHomeDirectory(),
                            cols: cols, rows: rows, launch: Launch(req))
                sessions[id] = s
            }
            lock.unlock()
            guard let session = s else { close(fd); return }
            session.attach(fd)
            while let h = readExactly(fd, 5) {
                let len = Int(h[1]) << 24 | Int(h[2]) << 16 | Int(h[3]) << 8 | Int(h[4])
                guard len <= 1 << 20, let p = readExactly(fd, len) else { break }
                if h[0] == 0 { session.typed(); session.proc.send(data: p[...]) }
                else if h[0] == 1, p.count == 4 { session.resize(cols: Int(p[0]) << 8 | Int(p[1]), rows: Int(p[2]) << 8 | Int(p[3])) }
            }
            session.detach(fd)
        default:
            close(fd)
        }
    }

    /// What a new session starts, from an attach request. Each field may be missing (an older app): then it is what
    /// the daemon always started, the login shell with -l and the daemon's own environment.
    struct Launch: Equatable {
        var shell: String, args: [String], env: [String: String]

        init(_ req: [String: Any], environment: [String: String] = ProcessInfo.processInfo.environment) {
            let asked = (req["shell"] as? String)?.trimmingCharacters(in: .whitespaces) ?? ""
            shell = asked.isEmpty ? environment["SHELL"] ?? "/bin/zsh" : Self.find(asked, path: environment["PATH"] ?? "")
            args = req["args"] as? [String] ?? ["-l"]
            env = req["env"] as? [String: String] ?? [:]
        }

        /// "fish" as /opt/homebrew/bin/fish: the first folder in PATH (or a usual one) that has it. A path is kept.
        private static func find(_ shell: String, path: String) -> String {
            let shell = (shell as NSString).expandingTildeInPath
            guard !shell.contains("/") else { return shell }
            let dirs = path.split(separator: ":").map(String.init) + ["/opt/homebrew/bin", "/usr/local/bin", "/bin", "/usr/bin"]
            return dirs.map { $0 + "/" + shell }.first { FileManager.default.isExecutableFile(atPath: $0) } ?? shell
        }
    }

    /// Claude Code animates a glyph in front of the topic; without it the title only changes with the topic.
    static func topic(of title: String) -> String? {
        let topic = String(title.drop { !$0.isLetter && !$0.isNumber }).trimmingCharacters(in: .whitespaces)
        return topic.isEmpty ? nil : topic
    }

    /// Whether a window title of Claude Code says it is working. Its title starts with ✳ while it waits for a prompt
    /// and with an animated glyph while it works (◐ and ◑ in 2.1.351, braille dots in older versions).
    static func working(_ title: String) -> Bool {
        guard let first = title.first else { return false }
        return !first.isLetter && !first.isNumber && !first.isWhitespace && first != "✳"
    }

    /// Finds window titles (ESC ] 0 or 2 ; text, ended by BEL or ESC \) in output that arrives in arbitrary pieces.
    struct TitleScanner {
        private var escape = false
        private var osc: [UInt8]?  // the sequence being read, nil outside one
        /// What the last complete title says, see `working`.
        private(set) var working = false

        /// The last topic completed in `bytes`, if any.
        mutating func feed(_ bytes: ArraySlice<UInt8>) -> String? {
            var found: String?
            for b in bytes {
                if osc == nil {
                    if escape, b == 0x5D { osc = [] }
                } else if b == 0x07 || b == 0x1B {
                    if let o = osc, o.starts(with: [0x30, 0x3B]) || o.starts(with: [0x32, 0x3B]) {
                        let title = String(decoding: o.dropFirst(2), as: UTF8.self)
                        working = Daemon.working(title)
                        found = Daemon.topic(of: title) ?? found
                    }
                    osc = nil
                } else if b == 0x18 || b == 0x1A {  // CAN and SUB abort a sequence
                    osc = nil
                } else if osc!.count < 4096 {  // other sequences (clipboard, images) can be megabytes
                    osc!.append(b)
                }
                escape = b == 0x1B
            }
            return found
        }
    }

    /// Spots Claude Code's dialogs in its output. It writes words apart by moving the cursor, not with spaces, so
    /// the text is compared without escape sequences and without whitespace, case ignored.
    struct PromptScanner {
        /// Footers of the dialogs that wait for an answer: folder trust ("Enter to confirm · Esc to cancel"),
        /// tool permission ("Esc to cancel · Tab to amend"). Not "esc to interrupt", shown while Claude works.
        static let markers = ["itrustthisfolder", "esctocancel"].map { Array($0.utf8) }
        private var escape = false, csi = false
        private var osc = false
        private var tail: [UInt8] = []

        /// Whether `bytes` finish showing a dialog.
        mutating func feed(_ bytes: ArraySlice<UInt8>) -> Bool {
            var found = false
            for b in bytes {
                if osc {  // a title or other OSC: ends with BEL or ESC
                    if b == 0x07 || b == 0x1B { osc = false; escape = b == 0x1B }
                    continue
                }
                if csi {  // ESC [ parameters, then a final byte from @ to ~
                    if b >= 0x40 && b <= 0x7E { csi = false }
                    continue
                }
                if escape {
                    escape = false
                    if b == 0x5B { csi = true } else if b == 0x5D { osc = true }
                    continue
                }
                if b == 0x1B { escape = true; continue }
                if b <= 0x20 || b == 0x7F { continue }
                tail.append(b >= 0x41 && b <= 0x5A ? b + 0x20 : b)
                if tail.count > 64 { tail.removeFirst(tail.count - 32) }
                if Self.markers.contains(where: { tail.count >= $0.count && tail.suffix($0.count).elementsEqual($0) }) { found = true }
            }
            return found
        }
    }

    final class Session: LocalProcessDelegate {
        let id: String, project: String, cwd: String
        let created = Date()
        /// What `title` says while the shell is in front.
        let shellName: String
        private(set) var proc: LocalProcess!
        fileprivate private(set) var topic: String?  // guarded by Daemon.lock: the session's own is held while writing to clients
        fileprivate var name: String?  // guarded by Daemon.lock
        fileprivate private(set) var spinning = false  // the last title says Claude works; written on the pty queue under Daemon.lock
        fileprivate private(set) var asking = false  // a dialog of Claude's waits for an answer; guarded by Daemon.lock
        private var titles = TitleScanner()  // only touched on the pty queue
        private var prompts = PromptScanner()  // only touched on the pty queue
        private let lock = NSLock()
        private var clients: [Int32] = []
        private var replay = [UInt8]()
        private var size: winsize

        init(id: String, project: String, cwd: String, cols: Int, rows: Int, launch: Launch = Launch([:])) {
            self.id = id; self.project = project; self.cwd = cwd
            shellName = URL(fileURLWithPath: launch.shell).lastPathComponent
            size = winsize(ws_row: UInt16(clamping: rows), ws_col: UInt16(clamping: cols), ws_xpixel: 0, ws_ypixel: 0)
            proc = LocalProcess(delegate: self, dispatchQueue: DispatchQueue(label: "pty.\(id)"))
            var env = ClaudeCommand.own(ProcessInfo.processInfo.environment)
            env["TERM"] = "xterm-256color"
            env["COLORTERM"] = "truecolor"
            env["TERM_PROGRAM"] = "Architect"
            // Identity of whatever launched the app must not leak into its shells: zsh would "restore" an
            // Apple Terminal session, and `claude` would think it is nested inside another Claude Code or use
            // its config folder (ClaudeCommand.own drops those).
            for key in ["TERM_PROGRAM_VERSION", "TERM_SESSION_ID"] { env[key] = nil }
            if (env["LANG"] ?? "").isEmpty { env["LANG"] = "en_US.UTF-8" }
            env.merge(launch.env) { $1 }
            env["ARCHITECT_TERMINAL_ID"] = id  // which terminal a Claude Code hook event comes from
            proc.startProcess(executable: launch.shell, args: launch.args, environment: env.map { "\($0.key)=\($0.value)" }, currentDirectory: cwd)
        }

        /// The program in front (see `list`), and whether it is another than the shell.
        func foreground() -> (title: String, busy: Bool) {
            if case .success(let dup?) = proc.duplicatePrimaryDescriptor() {
                defer { close(dup) }
                let pg = tcgetpgrp(dup)
                let busy = pg > 0 && pg != proc.shellPid  // the shell leads its own process group
                var name = [CChar](repeating: 0, count: 256)
                // Claude Code's binary is named after its version (…/claude/versions/2.1.347): call it claude.
                var path = [CChar](repeating: 0, count: 4096)
                if pg > 0, proc_pidpath(pg, &path, 4096) > 0, String(cString: path).contains("/claude/versions/") { return ("claude", busy) }
                if pg > 0, proc_name(pg, &name, 256) > 0 { return (String(cString: name), busy) }
            }
            return (shellName, false)
        }

        /// The shell's current folder, read from the system: it follows `cd` also when the shell does not report it.
        func dir() -> String? {
            var info = proc_vnodepathinfo()
            let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
            guard proc.shellPid > 0, proc_pidinfo(proc.shellPid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
            let path = withUnsafeBytes(of: info.pvi_cdir.vip_path) { String(cString: $0.bindMemory(to: CChar.self).baseAddress!) }
            return path.isEmpty ? nil : path
        }

        /// Sends the replay and registers the client under one lock, so no live byte is lost or reordered.
        func attach(_ fd: Int32) {
            lock.lock()
            let ok = replay.isEmpty || Daemon.writeAll(fd, replay)
            if ok { clients.append(fd) }
            lock.unlock()
            if !ok { shutdown(fd, SHUT_RDWR); return }
            if case .success(let dup?) = proc.duplicatePrimaryDescriptor() {
                let pg = tcgetpgrp(dup)
                close(dup)
                if pg > 0 { killpg(pg, SIGWINCH) }
            }
        }

        /// Keyboard input from a client: whatever the dialog asked has been answered (or it redraws and asks again).
        func typed() {
            Daemon.lock.lock(); asking = false; Daemon.lock.unlock()
        }

        /// Called by the connection thread when its read side ends; the only place a client fd is closed.
        func detach(_ fd: Int32) {
            lock.lock(); clients.removeAll { $0 == fd }; lock.unlock()
            close(fd)
        }

        func resize(cols: Int, rows: Int) {
            size = winsize(ws_row: UInt16(clamping: rows), ws_col: UInt16(clamping: cols), ws_xpixel: 0, ws_ypixel: 0)
            _ = proc.updateWindowSize(&size)
        }

        func kill() {
            let pid = proc.shellPid
            if pid > 0 { killpg(pid, SIGHUP) }
            disconnectAll()
        }

        /// Wakes every connection thread (their read fails), which then closes its own fd.
        private func disconnectAll() {
            lock.lock(); let all = clients; clients = []; lock.unlock()
            for fd in all { shutdown(fd, SHUT_RDWR) }
        }

        func dataReceived(slice: ArraySlice<UInt8>) {
            let was = titles.working
            let t = titles.feed(slice)
            let dialog = prompts.feed(slice)
            if t != nil || titles.working != spinning || dialog || (titles.working && !was) {
                Daemon.lock.lock()
                topic = t ?? topic; spinning = titles.working
                if dialog { asking = true } else if titles.working && !was { asking = false }  // answered: Claude works again
                Daemon.lock.unlock()
            }
            lock.lock()
            replay += slice
            if replay.count > 256 * 1024 { replay.removeFirst(replay.count - 256 * 1024) }
            let bytes = Array(slice)
            var dead = [Int32]()
            for fd in clients where !Daemon.writeAll(fd, bytes) { dead.append(fd) }
            clients.removeAll { dead.contains($0) }
            lock.unlock()
            for fd in dead { shutdown(fd, SHUT_RDWR) }
        }

        func processTerminated(_ source: LocalProcess, exitCode: Int32?) {
            Daemon.lock.lock(); if Daemon.sessions[id] === self { Daemon.sessions[id] = nil }; Daemon.lock.unlock()
            disconnectAll()
        }

        func getWindowSize() -> winsize { size }
    }
}
