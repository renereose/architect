import SwiftUI

/// "Continue on <PC>": what goes there and what does not. The PC's page then asks for the folder and gets the code.
struct ContinueView: View {
    let project: Project
    let computer: RemoteComputer
    @Environment(\.dismiss) private var dismiss
    @State private var check: ContinueCheck?
    @State private var busy = false
    @State private var problem: String?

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
            computer.take(project, remote: c.remote, branch: c.branch)
            dismiss()
        }
    }
}
