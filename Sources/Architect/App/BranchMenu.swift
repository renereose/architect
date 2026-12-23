import SwiftUI

/// The project's current branch in the header. Its menu switches branch, picks which worktree is the
/// project's active folder, and creates a worktree. Hidden for folders that are not git repositories.
struct BranchMenu: View {
    @EnvironmentObject private var store: Store
    @Binding var project: Project
    @State private var git: Git.State?
    @State private var error: String?
    @State private var naming = false
    @State private var newBranch = ""

    var body: some View {
        HStack(spacing: 0) {  // not a Group: an empty Group has no view for .task to run on
            if let git {
                Menu {
                    Section("Switch branch") {
                        ForEach(git.branches, id: \.self) { branch in
                            Button { switchTo(branch) } label: { row(branch, checked: branch == git.branch) }
                                // git refuses a branch that another worktree has checked out
                                .disabled(branch != git.branch && git.worktrees.contains { $0.branch == branch })
                        }
                    }
                    Section("Worktrees") {
                        ForEach(git.worktrees, id: \.self) { worktree in
                            Button { activate(worktree.path) } label: {
                                row("\(URL(fileURLWithPath: worktree.path).lastPathComponent) · \(worktree.branch)",
                                    checked: worktree.path.realPath == project.activePath.realPath)
                            }
                        }
                        Button("New worktree…") { newBranch = ""; naming = true }
                    }
                } label: {
                    Label(git.branch, systemImage: "arrow.triangle.branch")
                        .font(.mono(.body))
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("Switch branch or worktree")
            }
        }
        .task(id: project.activePath) {
            while !Task.isCancelled {
                await refresh()
                await pollPause(3)  // ponytail: polling, because branches also change from the terminals
            }
        }
        .alert("Git", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK") {}
        } message: {
            Text(error ?? "")
        }
        .alert("New worktree", isPresented: $naming) {
            TextField("Branch name", text: $newBranch)
            Button("Create") { createWorktree() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Checks the branch out (creating it if needed) in a folder next to the repository and makes that folder this project's active one.")
        }
    }

    @ViewBuilder private func row(_ title: String, checked: Bool) -> some View {
        if checked { Label(title, systemImage: "checkmark") } else { Text(title) }
    }

    private func refresh() async {
        // A worktree removed behind our back: fall back to the main checkout.
        if let w = project.worktree, await Task.detached(operation: { Far.sure { CodeFiles.isFolder(w) } }).value == .some(nil), project.worktree == w { project.worktree = nil }
        let dir = project.activePath
        guard let state = await Task.detached(operation: { Far.sure { Git.state(in: dir) } }).value else { return }
        if state != git { git = state }
    }

    private func switchTo(_ branch: String) {
        let dir = project.activePath
        Task {
            error = await Task.detached { Git.switchBranch(branch, in: dir) }.value
            await refresh()
        }
    }

    private func activate(_ path: String) {
        project.worktree = path.realPath == project.path.realPath ? nil : path
        store.installHooks(in: path, claude: project.claude)  // a worktree is its own folder, with its own .claude/settings.local.json
    }

    private func createWorktree() {
        let branch = newBranch, repo = project.path
        Task {
            let result = await Task.detached { Git.addWorktree(branch: branch, repo: repo) }.value
            if let path = result.path { activate(path) } else { error = result.error }
        }
    }
}
