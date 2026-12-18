import SwiftUI

/// Nodes in columns, edges in one Canvas behind them.
struct ArchGraphView: View {
    let file: ArchFile
    let cards: [RuntimeCard]
    private var w: CGFloat { ArchScan.w }
    private var h: CGFloat { ArchScan.h }

    var body: some View {
        let (frames, size) = ArchScan.frames(file)
        let edges = (file.edges ?? []).filter { e in frames[e.from].map { a in frames[e.to].map { $0 != a } ?? false } ?? false }
        let curves = edges.map { ArchScan.curve(frames[$0.from]!, frames[$0.to]!) }
        return ScrollView([.horizontal, .vertical]) {
            ZStack(alignment: .topLeading) {
                Canvas { ctx, _ in
                    let texts = edges.map { e in (e.label ?? "").isEmpty ? nil : ctx.resolve(Text(e.label!).font(.ui(.caption)).foregroundColor(Theme.secondary)) }
                    let sizes = texts.map { $0?.measure(in: CGSize(width: 200, height: 30)) ?? .zero }
                    let spots = ArchScan.placeLabels(curves, sizes: sizes.map { CGSize(width: $0.width + 10, height: $0.height + 4) })
                    for i in edges.indices { draw(curves[i], texts[i], sizes[i], spots[i], &ctx) }
                }
                ForEach(file.nodes) { n in
                    if let f = frames[n.id], !(n.id.isEmpty) { NodeBox(node: n, card: ArchScan.status(n, cards)).frame(width: w, height: h).position(x: f.midX, y: f.midY) }
                }
            }.frame(width: size.width, height: size.height)
        }
        .background(Theme.bg)
        .overlay(RoundedRectangle(cornerRadius: Radius.l).stroke(Theme.line, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: Radius.l))
    }

    private func draw(_ k: ArchCurve, _ txt: GraphicsContext.ResolvedText?, _ sz: CGSize, _ mid: CGPoint, _ ctx: inout GraphicsContext) {
        var p = Path()
        let t = k.t
        p.move(to: k.s); p.addCurve(to: t, control1: k.c1, control2: k.c2)
        let col = Theme.secondary
        ctx.stroke(p, with: .color(col), lineWidth: 2)
        let ang = atan2(t.y - k.c2.y, t.x - k.c2.x), L: CGFloat = 9
        var ar = Path()
        ar.move(to: t)
        ar.addLine(to: CGPoint(x: t.x - L * cos(ang - 0.45), y: t.y - L * sin(ang - 0.45)))
        ar.addLine(to: CGPoint(x: t.x - L * cos(ang + 0.45), y: t.y - L * sin(ang + 0.45)))
        ar.closeSubpath()
        ctx.fill(ar, with: .color(col))
        if let txt {
            ctx.fill(Path(roundedRect: CGRect(x: mid.x - sz.width / 2 - 5, y: mid.y - sz.height / 2 - 2, width: sz.width + 10, height: sz.height + 4), cornerRadius: Radius.m), with: .color(Theme.bg))
            ctx.draw(txt, at: mid, anchor: .center)
        }
    }
}

private struct NodeBox: View {
    let node: ArchNode
    let card: RuntimeCard?

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xxs) {
            Text(node.name ?? node.id).font(.ui(.large, .semibold)).foregroundStyle(Theme.primary).lineLimit(1)
            Text(subtitle).font(.ui(.body)).foregroundStyle(Theme.secondary).lineLimit(2)
            Spacer(minLength: 0)
        }
        .padding(Space.m).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Radius.l))
        .overlay(RoundedRectangle(cornerRadius: Radius.l).stroke(border, lineWidth: 1.5))
    }

    private var border: Color {
        switch card?.origin { case .docker: Theme.blue.opacity(0.5); case .terminal, .local: Theme.accent.opacity(0.5); default: Theme.focus }
    }

    private var subtitle: String {
        guard let c = card else { return node.detail ?? "not running" }
        let port = (node.port.flatMap { c.ports.contains($0) ? $0 : nil } ?? c.ports.first).map { " :\($0)" } ?? ""
        switch c.origin {
        case .docker: return "docker ·" + (port.isEmpty ? " running" : port)
        case .terminal: return "terminal · \(c.name)\(port)"
        case .local: return "local · \(c.name)\(port)"
        case .stopped: return "stopped · \(c.meta)"
        }
    }
}
