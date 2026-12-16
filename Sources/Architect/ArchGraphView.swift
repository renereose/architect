import SwiftUI

/// Nodes in columns, edges in one Canvas behind them.
struct ArchGraphView: View {
    let file: ArchFile
    let cards: [RuntimeCard]
    private let w: CGFloat = 168, h: CGFloat = 72, vgap: CGFloat = 28, hgap: CGFloat = 110, pad: CGFloat = 24

    var body: some View {
        let cols = ArchScan.layers(file)
        var frames: [String: CGRect] = [:]
        for (c, ids) in cols.enumerated() { for (r, id) in ids.enumerated() {
            frames[id] = CGRect(x: pad + CGFloat(c) * (w + hgap), y: pad + CGFloat(r) * (h + vgap), width: w, height: h)
        } }
        let size = CGSize(width: pad * 2 + CGFloat(cols.count) * w + CGFloat(max(cols.count - 1, 0)) * hgap,
                          height: pad * 2 + CGFloat(cols.map(\.count).max() ?? 0) * (h + vgap) - vgap)
        return ScrollView([.horizontal, .vertical]) {
            ZStack(alignment: .topLeading) {
                Canvas { ctx, _ in
                    for e in file.edges ?? [] { if let a = frames[e.from], let b = frames[e.to], a != b { draw(e, a, b, &ctx) } }
                }
                ForEach(file.nodes) { n in
                    if let f = frames[n.id], !(n.id.isEmpty) { NodeBox(node: n, card: ArchScan.status(n, cards)).frame(width: w, height: h).position(x: f.midX, y: f.midY) }
                }
            }.frame(width: size.width, height: size.height)
        }
        .background(Theme.bg)
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.line, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    private func draw(_ e: ArchEdge, _ a: CGRect, _ b: CGRect, _ ctx: inout GraphicsContext) {
        var p = Path(), s: CGPoint, t: CGPoint, c1: CGPoint, c2: CGPoint
        if b.minX > a.maxX {
            s = CGPoint(x: a.maxX, y: a.midY); t = CGPoint(x: b.minX, y: b.midY)
            c1 = CGPoint(x: s.x + 50, y: s.y); c2 = CGPoint(x: t.x - 50, y: t.y)
        } else {  // same column or backwards: bulge out to the right of both
            s = CGPoint(x: a.maxX, y: a.midY); t = CGPoint(x: b.maxX, y: b.midY)
            let x = max(a.maxX, b.maxX) + 70
            c1 = CGPoint(x: x, y: s.y); c2 = CGPoint(x: x, y: t.y)
        }
        p.move(to: s); p.addCurve(to: t, control1: c1, control2: c2)
        let col = Color(hex: 0x7D8696)
        ctx.stroke(p, with: .color(col), lineWidth: 2)
        let ang = atan2(t.y - c2.y, t.x - c2.x), L: CGFloat = 9
        var ar = Path()
        ar.move(to: t)
        ar.addLine(to: CGPoint(x: t.x - L * cos(ang - 0.45), y: t.y - L * sin(ang - 0.45)))
        ar.addLine(to: CGPoint(x: t.x - L * cos(ang + 0.45), y: t.y - L * sin(ang + 0.45)))
        ar.closeSubpath()
        ctx.fill(ar, with: .color(col))
        if let l = e.label, !l.isEmpty {
            let mid = CGPoint(x: (s.x + 3 * c1.x + 3 * c2.x + t.x) / 8, y: (s.y + 3 * c1.y + 3 * c2.y + t.y) / 8)
            let txt = ctx.resolve(Text(l).font(.system(size: 11)).foregroundColor(Theme.secondary))
            let sz = txt.measure(in: CGSize(width: 200, height: 30))
            ctx.fill(Path(roundedRect: CGRect(x: mid.x - sz.width / 2 - 5, y: mid.y - sz.height / 2 - 2, width: sz.width + 10, height: sz.height + 4), cornerRadius: 8), with: .color(Theme.bg))
            ctx.draw(txt, at: mid, anchor: .center)
        }
    }
}

private struct NodeBox: View {
    let node: ArchNode
    let card: RuntimeCard?

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(node.name ?? node.id).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.primary).lineLimit(1)
            Text(subtitle).font(.system(size: 12)).foregroundStyle(Theme.secondary).lineLimit(2)
            Spacer(minLength: 0)
        }
        .padding(10).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(border, lineWidth: 1.5))
    }

    private var border: Color {
        switch card?.origin { case .docker: Color(hex: 0x2F5A94); case .terminal, .local: Color(hex: 0x7A5A22); default: Color(hex: 0x4A505C) }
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
