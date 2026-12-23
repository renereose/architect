import Foundation

/// What a command on the other computer said when it did not work. A lost connection is a `LinkError`.
struct FarError: LocalizedError {
    let text: String
    var errorDescription: String? { text }
}

/// Calls to a paired computer over one stream: its commands, its events, and what its terminals print. The protocol is
/// the doc comment of `windows/src-tauri/src/remote.rs`. Safe from every thread; without a connection each call fails
/// at once.
final class Far: @unchecked Sendable {
    typealias Answer = Result<Any, Error>
    let id: String
    /// Both are called on the thread that reads, in the order things came.
    var onEvent: (String, Any) -> Void = { _, _ in }
    var onEnd: () -> Void = {}

    private let lock = NSLock()
    private var some = false
    /// The computer shares only some folders with this Mac: no terminals, web servers or scans. It keeps to that itself;
    /// here it decides what is offered.
    var limited: Bool { get { locked { some } } set { locked { some = newValue } } }
    private var stream: LinkStream?
    private var last = 0
    private var waiting: [Int: (Answer) -> Void] = [:]
    private var channels: [UInt32: (Data) -> Void] = [:]
    /// The ids its projects have there, by their folders as this Mac writes them, and by their ids here.
    private var projects: (folders: [String: String], ids: [UUID: String]) = ([:], [:])
    private let writes = DispatchQueue(label: "far.writes")

    init(_ id: String) {
        self.id = id
        Self.registry.withLock { $0[id] = self }
    }

    // MARK: finding it

    private final class Registry: @unchecked Sendable {
        private let lock = NSLock()
        private var all: [String: Far] = [:]
        func withLock<T>(_ work: (inout [String: Far]) -> T) -> T { lock.lock(); defer { lock.unlock() }; return work(&all) }
    }
    private static let registry = Registry()

    /// The computer a path is on, and the path there. Nil for one of this Mac.
    static func at(_ path: String) -> (far: Far, there: String)? {
        guard let (computer, there) = FarPath.split(path) else { return nil }
        // One that is not paired any more can't be reached, which its calls then say.
        return (registry.withLock { $0[computer] } ?? Far(computer), there)
    }

    /// The computer and the id a project has there, by its own folder or its worktree.
    static func project(_ folder: String) -> (far: Far, id: String)? {
        guard let far = at(folder)?.far else { return nil }
        return (far, far.locked { far.projects.folders[folder] } ?? "")
    }

    func use(projects new: [(id: String, project: Project)]) {
        var folders: [String: String] = [:], ids: [UUID: String] = [:]
        for (id, p) in new { ids[p.id] = id; folders[p.path] = id; if let w = p.worktree { folders[w] = id } }
        locked { projects = (folders, ids) }
    }

    func project(_ id: UUID) -> String? { locked { projects.ids[id] } }

    // MARK: calling

    /// Sends a call; `then` gets the answer on another thread. Calls start there in the order they are sent.
    func send(_ command: String, _ args: [String: Any] = [:], then: @escaping (Answer) -> Void = { _ in }) {
        lock.lock()
        guard let stream else { lock.unlock(); return then(.failure(LinkError(text: "The computer can't be reached."))) }
        last += 1
        guard let data = try? JSONSerialization.data(withJSONObject: ["id": last, "cmd": command, "args": args]) else {
            lock.unlock()
            return then(.failure(FarError(text: "That can't be sent.")))
        }
        waiting[last] = then
        writes.async { if !stream.write(withUnsafeBytes(of: UInt32(data.count).bigEndian) { Data($0) } + data) { stream.end() } }
        lock.unlock()
    }

    @discardableResult
    func ask(_ command: String, _ args: [String: Any] = [:]) async throws -> Any {
        try await withCheckedThrowingContinuation { done in send(command, args) { done.resume(with: $0) } }
    }

    /// Waits for the answer. For work off the main thread; the main thread waits no longer than a moment.
    @discardableResult
    func call(_ command: String, _ args: [String: Any] = [:], seconds: Double = 60) throws -> Any {
        final class Box: @unchecked Sendable { var answer: Answer = .failure(LinkError(text: "The computer did not answer.")) }
        let done = DispatchSemaphore(value: 0), box = Box(), slot = NSLock()
        send(command, args) { a in slot.lock(); box.answer = a; slot.unlock(); done.signal() }
        _ = done.wait(timeout: .now() + (Thread.isMainThread ? min(seconds, 5) : seconds))
        slot.lock(); defer { slot.unlock() }
        if case .failure(let e) = box.answer, e is LinkError { Thread.current.threadDictionary[Self.lost] = true }
        return try box.answer.get()
    }

    private static let lost = "architect.far.lost"

    /// What `work` gives, or nil when the connection failed under it: then a file it did not find may well be there.
    static func sure<T>(_ work: () -> T) -> T? {
        let thread = Thread.current.threadDictionary
        thread.removeObject(forKey: lost)
        let found = work()
        return thread[lost] == nil ? found : nil
    }

    // MARK: channels

    /// A channel for a command's arguments; `heard` gets its bytes on the reading thread, and none at all once another
    /// window has the terminal.
    func channel(_ heard: @escaping (Data) -> Void) -> (id: UInt32, argument: String) {
        locked {
            var id = UInt32.random(in: 1...UInt32.max)
            while channels[id] != nil { id = UInt32.random(in: 1...UInt32.max) }
            channels[id] = heard
            return (id, "__CHANNEL__:\(id)")
        }
    }

    func close(channel: UInt32) { locked { channels[channel] = nil } }

    // MARK: the connection

    /// Goes on with a new connection.
    func use(_ new: LinkStream) {
        end()
        locked { stream = new }
        Thread.detachNewThread { [weak self] in
            while let head = new.exactly(5) {
                let length = head[1...4].reduce(0) { $0 << 8 | Int($1) }
                guard let data = new.exactly(length), let self else { break }
                self.heard(head[0], Data(data))
            }
            self?.ended(new)
        }
    }

    func end() { locked { stream }?.end() }

    private func ended(_ old: LinkStream) {
        lock.lock()
        guard stream === old else { return lock.unlock() }
        stream = nil
        let left = waiting.values
        waiting = [:]
        channels = [:]
        lock.unlock()
        left.forEach { $0(.failure(LinkError(text: "The connection was lost."))) }
        onEnd()
    }

    private func heard(_ kind: UInt8, _ data: Data) {
        if kind == 1 {
            guard data.count >= 8 else { return }
            let id = data.prefix(4).reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
            return locked { channels[id] }?(Data(data.dropFirst(8))) ?? ()
        }
        guard let said = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        if let event = said["event"] as? String { return onEvent(event, said["payload"] ?? NSNull()) }
        guard let id = said["id"] as? Int, let then = locked({ waiting.removeValue(forKey: id) }) else { return }
        if let why = said["error"] { then(.failure(FarError(text: why as? String ?? "\(why)"))) } else { then(.success(said["ok"] ?? NSNull())) }
    }

    @discardableResult
    private func locked<T>(_ work: () -> T) -> T { lock.lock(); defer { lock.unlock() }; return work() }
}
