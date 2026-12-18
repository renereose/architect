import AppKit
import SwiftUI
import Observation

/// A plugin command run in the background: `/bin/zsh -lc <line>` in the project's folder, its output (stdout and
/// stderr together) shown in a sheet over the window. Closing the sheet stops it if it is still running.
@MainActor @Observable
final class PluginRun {
    let title: String
    let line: String
    private(set) var output = ""
    /// The exit status, once it has ended.
    private(set) var status: Int32?
    @ObservationIgnored private let process = Process()
    /// Held until closed, which also breaks the loop through its view.
    @ObservationIgnored private var sheet: NSWindow?

    private init(title: String, line: String) {
        self.title = title
        self.line = line
    }

    static func start(_ c: PluginCommand, in dir: String) {
        let run = PluginRun(title: c.title, line: c.run)
        run.launch(in: dir)
        let sheet = NSWindow(contentViewController: NSHostingController(rootView: PluginRunSheet(run: run)))
        sheet.isReleasedWhenClosed = false
        run.sheet = sheet
        if let parent = NSApp.keyWindow ?? NSApp.mainWindow { parent.beginSheet(sheet) } else { sheet.makeKeyAndOrderFront(nil) }
    }

    private func launch(in dir: String) {
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-lic", line] // interactive: ~/.zshrc often sets the PATH
        process.currentDirectoryURL = URL(fileURLWithPath: dir, isDirectory: true)
        process.standardOutput = pipe
        process.standardError = pipe
        process.standardInput = FileHandle.nullDevice
        // Main queue, not Tasks: the chunks and the end arrive in the order they happened.
        pipe.fileHandleForReading.readabilityHandler = { [weak self] h in
            let data = h.availableData
            if data.isEmpty { h.readabilityHandler = nil; return }
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.append(data) } }
        }
        process.terminationHandler = { [weak self] p in
            let status = p.terminationStatus
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.status = status } }
        }
        do { try process.run() } catch { output = error.localizedDescription; status = -1 }
    }

    // ponytail: a character split across two reads shows as two replacement marks; keeps the last 200 KB only.
    private func append(_ data: Data) {
        output += String(decoding: data, as: UTF8.self)
        if output.utf8.count > 200_000 { output = String(output.suffix(150_000)) }
    }

    func stop() { if process.isRunning { process.terminate() } }

    func close() {
        stop()
        guard let sheet else { return }
        self.sheet = nil
        if let parent = sheet.sheetParent { parent.endSheet(sheet) } else { sheet.close() }
    }
}
