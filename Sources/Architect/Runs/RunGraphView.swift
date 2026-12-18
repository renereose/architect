import SwiftUI

/// Main session on top, subagents below in rows of as many as fit (at most 4), joined by a bus line.
struct RunGraphView: View {
    let run: Run
    @Binding var selected: String?
    private let w: CGFloat = 184, h: CGFloat = 80, gap: CGFloat = 24, vgap: CGFloat = 44
    private var wire: Color { Theme.secondary }

    var body: some View {
        GeometryReader { geo in
            let per = max(1, min(4, Int((geo.size.width - 48 + gap) / (w + gap))))
            let rows = stride(from: 0, to: run.agents.count, by: per).map { Array(run.agents[$0..<min($0 + per, run.agents.count)]) }
            ScrollView([.horizontal, .vertical]) {
                VStack(spacing: 0) {
                    node(run.main)
                    ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                        connector(count: row.count)
                        HStack(spacing: gap) { ForEach(row) { node($0) } }
                    }
                }
                .padding(Space.xxl).frame(minWidth: geo.size.width, minHeight: geo.size.height, alignment: .top)
            }
        }
        .background(Theme.bg)
        .overlay(RoundedRectangle(cornerRadius: Radius.l).stroke(Theme.line, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: Radius.l))
    }

    /// Stem down from the parent, a bus across the children's centres, and a stem to each child.
    private func connector(count: Int) -> some View {
        let rowW = CGFloat(count) * w + CGFloat(count - 1) * gap
        return ZStack(alignment: .top) {
            Rectangle().fill(wire).frame(width: 2, height: vgap / 2)
            if count > 1 { Rectangle().fill(wire).frame(width: rowW - w, height: 2).offset(y: vgap / 2 - 1) }
            HStack(spacing: gap) {
                ForEach(0..<count, id: \.self) { _ in Rectangle().fill(wire).frame(width: 2, height: vgap / 2).frame(width: w) }
            }.offset(y: vgap / 2)
        }
        .frame(width: rowW, height: vgap, alignment: .top)
    }

    private func node(_ a: AgentRun) -> some View {
        let on = selected == a.id
        let status = a.finished ? "done" : "working"
        let dur = a.started.map { RunsScan.duration(((a.finished ? a.ended : nil) ?? Date()).timeIntervalSince($0)) } ?? ""
        let model = a.model.isEmpty ? "" : RunsScan.modelName(a.model) + " · "
        return Button { selected = on ? nil : a.id } label: {
            VStack(alignment: .leading, spacing: Space.xs) {
                Text(a.name).font(.ui(.large, .bold)).foregroundStyle(Theme.primary).lineLimit(1)
                Text("\(model)\(RunsScan.tokens(a.shown)) tokens · \(status) \(dur)")
                    .font(.ui(.body)).foregroundStyle(Theme.secondary).lineLimit(2)
            }
            .padding(Space.m).frame(width: w, height: h, alignment: .topLeading)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: Radius.l))
            .overlay(RoundedRectangle(cornerRadius: Radius.l).stroke(a.finished ? Theme.green : Theme.accent, lineWidth: on ? 3 : 1))
        }
        .buttonStyle(TileStyle(radius: Radius.l))
    }
}
