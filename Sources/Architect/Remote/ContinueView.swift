import SwiftUI

/// "Continue on <PC>": what goes there and what does not, then where it goes.
struct ContinueView: View {
    let project: Project
    let computer: RemoteComputer
    @Environment(\.dismiss) private var dismiss
    @State private var check: ContinueCheck?
    @State private var busy = false
    @State private var problem: String?
    /// A project there with the same remote.
    @State private var known: (name: String, tasks: Int)?
    @State private var choosing: FolderChoice?

    var body: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            Text("Continue \(project.name) on \(computer.name)").font(.ui(.display, .semibold)).foregroundStyle(Theme.primary)
            if let c = check {
                if let why = c.blocked {
                    Text(why).foregroundStyle(Theme.primary)
                    Text("\(computer.name) gets the project through git. Commit and push it first, then try again.").foregroundStyle(Theme.secondary)
                } else {
                    Text("\(computer.name) gets the branch \(c.branch) from \(c.remote), with its own git login. The tasks and decisions go along.").foregroundStyle(Theme.primary)
                    if c.toPush { Text("The branch has commits that are only on this Mac. They are pushed to \(c.remote) first.").foregroundStyle(Theme.accent) }
                    if !c.stay.isEmpty { list("Branches that stay on this Mac, because they were not pushed", c.stay) }
                    if !c.ignored.isEmpty { list("Files git ignores, which do not go along", c.ignored) }
                    Text("Claude's conversations stay here. Start a new session there from the task.").foregroundStyle(Theme.secondary)
                }
            } else {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, minHeight: 80)
            }
            if let problem { Text(problem).foregroundStyle(Theme.error).textSelection(.enabled) }
            HStack {
                if busy { ProgressView().controlSize(.small) }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                if let c = check {
                    if c.blocked != nil { Button("Check Again") { look() } }
                    else { Button(c.toPush ? "Push and Continue" : "Continue", action: go).buttonStyle(ArchButton(primary: true)).keyboardShortcut(.defaultAction).disabled(busy || computer.state != .online) }
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .font(.ui(.body)).padding(Space.xxl).frame(width: 560).background(Theme.window)
        .buttonStyle(ArchButton())
        .onAppear(perform: look)
        .sheet(item: $choosing) { FolderPicker(computer: computer, choice: $0) }
        .confirmationDialog("\(known?.name ?? "") is on \(computer.name) already", isPresented: Binding(get: { known != nil }, set: { if !$0 { known = nil } })) {
            Button("Replace Its Tasks With This Mac's", role: .destructive) { hand(over: true) }
            Button("Keep Its Tasks") { hand(over: false) }
        } message: { Text("It gets the branch either way. There are \(known?.tasks ?? 0) tasks there and \(project.tasks.count) here.") }
    }

    private func list(_ title: String, _ items: [String]) -> some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Text(title).foregroundStyle(Theme.secondary)
            Text(items.prefix(12).joined(separator: "\n") + (items.count > 12 ? "\nand \(items.count - 12) more" : ""))
                .font(.mono(.caption)).foregroundStyle(Theme.primary).textSelection(.enabled)
        }
    }

    private func look() {
        check = nil
        let folder = project.activePath
        Task { check = await Task.detached { ContinueCheck.run(in: folder) }.value }
    }

    private func go() {
        guard let c = check else { return }
        busy = true
        problem = nil
        let folder = project.activePath
        Task {
            defer { busy = false }
            if c.toPush, let why = await Task.detached(operation: { ContinueCheck.push(c.branch, in: folder) }).value { problem = why; return }
            do {
                if let there = try await computer.far.ask("continue_known", ["remote": c.remote]) as? [String: Any] {
                    known = (there["name"] as? String ?? project.name, there["tasks"] as? Int ?? 0)
                } else {
                    choosing = FolderChoice(title: "Where should \(project.name) go?", button: "Put It Here") { parent in
                        try await computer.take(project, remote: c.remote, branch: c.branch, parent: parent, board: true)
                        dismiss()
                    }
                }
            } catch { problem = error.localizedDescription }
        }
    }

    private func hand(over board: Bool) {
        guard let c = check else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                try await computer.take(project, remote: c.remote, branch: c.branch, parent: "", board: board)
                dismiss()
            } catch { problem = error.localizedDescription }
        }
    }
}
