import Foundation

/// Runs `architect-link`, the program that holds the encrypted connections. It ends with the app: its input closes then.
@MainActor
final class LinkHelper {
    private var process: Process?
    private var starting: Task<Void, Error>?
    /// It ended without being told to.
    var onEnd: () -> Void = {}

    /// Next to the app's own program; in development the newest one that cargo built.
    nonisolated static let program: URL? = {
        let repo = URL(fileURLWithPath: #filePath).appendingPathComponent("../../../../link/target").standardizedFileURL
        let own = Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent("architect-link")
        if let own, FileManager.default.isExecutableFile(atPath: own.path) { return own }
        func built(_ u: URL) -> Date? { (try? FileManager.default.attributesOfItem(atPath: u.path))?[.modificationDate] as? Date }
        return ["release", "debug"].map { repo.appendingPathComponent($0 + "/architect-link") }.filter { built($0) != nil }.max { built($0)! < built($1)! }
    }()

    /// Returns once it answers.
    func start() async throws {
        if process?.isRunning == true, starting == nil { return }
        if let starting { return try await starting.value }
        let task = Task { try await launch() }
        starting = task
        defer { starting = nil }
        try await task.value
    }

    private func launch() async throws {
        guard let program = Self.program else { throw LinkError(text: "This copy of Architect has no connection helper (architect-link).") }
        let p = Process(), said = Pipe()
        p.executableURL = program
        p.arguments = [supportDir.path]
        p.standardInput = Pipe()  // held by the process object, so it stays open for as long as the app runs
        p.standardOutput = said
        p.terminationHandler = { [weak self] ended in
            Task { @MainActor in
                guard let self, self.process === ended else { return }
                self.process = nil
                self.onEnd()
            }
        }
        try p.run()
        let ready = await Task.detached { said.fileHandleForReading.availableData.starts(with: Data("ready".utf8)) }.value
        guard ready else { p.terminate(); throw LinkError(text: "The connection helper did not start.") }
        process = p
        if !p.isRunning { process = nil; throw LinkError(text: "The connection helper ended at once.") }
    }
}
