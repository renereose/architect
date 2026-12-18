import SwiftUI

/// The Agent runs tab: one Claude session as a graph of main session and subagents, plus their messages.
struct RunsView: View {
    @EnvironmentObject private var model: RunsModel
    let project: Project
    @State private var node: String?

    var body: some View {
        let list = model.sessions[project.id] ?? []
        let run = model.selected[project.id].flatMap { model.runs[$0] }
        Group {
            if let run {
                VStack(alignment: .leading, spacing: Space.l) {
                    header(run, list)
                    HStack(spacing: Space.l) {
                        RunGraphView(run: run, selected: $node)
                        RunMessagesView(run: run, selected: node)
                    }
                }
                .padding(Space.xl)
            } else {
                EmptyState("point.3.connected.trianglepath.dotted", list.isEmpty ? "No Claude sessions found for this folder yet." : "Pick a session.",
                           loading: model.sessions[project.id] == nil)
            }
        }
        .background(Theme.bg)
        .task(id: project.id) {
            while !Task.isCancelled {
                await model.refresh(project)
                await pollPause(3)
            }
        }
        .onChange(of: run?.id) { _ in node = nil }
    }

    private func header(_ run: Run, _ list: [RunsModel.Item]) -> some View {
        let all = [run.main] + run.agents
        let models = Set(all.map(\.model).filter { !$0.isEmpty }).count
        let n = run.agents.count
        let start = run.main.started.map { "started " + $0.formatted(date: .omitted, time: .shortened) + " · " } ?? ""
        return HStack(alignment: .firstTextBaseline, spacing: Space.l) {
            Text("Run: \(run.title)").font(.ui(.title, .semibold)).foregroundStyle(Theme.primary).lineLimit(1)
            Text("\(start)\(n) subagent\(n == 1 ? "" : "s") · \(models) model\(models == 1 ? "" : "s") · \(RunsScan.tokens(all.reduce(0) { $0 + $1.shown })) tokens")
                .font(.ui(.body)).foregroundStyle(Theme.secondary).lineLimit(1)
            Spacer()
            Menu("Sessions") {
                ForEach(list, id: \.file) { s in
                    Button((model.runs[s.file]?.title ?? String(s.id.prefix(8))) + " · " + s.modified.formatted(.relative(presentation: .named))) {
                        model.selected[project.id] = s.file
                        Task { await model.refresh(project) }
                    }
                }
            }.fixedSize()
        }
    }
}
