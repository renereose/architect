import SwiftUI

/// Commands | Agents | Skills in three columns; edges drawn in one Canvas behind fixed-size nodes.
struct SkillsGraphView: View {
    let items: [ClaudeItem]
    @Binding var selected: String?
    private let w: CGFloat = 168, h: CGFloat = 56, vgap: CGFloat = 16, cgap: CGFloat = 80, pad: CGFloat = 20, head: CGFloat = 24
    private let kinds: [ClaudeItem.Kind] = [.command, .agent, .skill]

    private var frames: [String: CGRect] {
        var f: [String: CGRect] = [:]
        for (c, k) in kinds.enumerated() {
            for (r, i) in items.filter({ $0.kind == k }).enumerated() {
                f[i.id] = CGRect(x: pad + CGFloat(c) * (w + cgap), y: pad + head + CGFloat(r) * (h + vgap), width: w, height: h)
            }
        }
        return f
    }

    private func linked(_ i: ClaudeItem) -> Bool {
        guard let s = selected, let sel = items.first(where: { $0.id == s }) else { return true }
        return i.id == s || sel.uses.contains(i.id) || sel.usedBy.contains(i.id)
    }

    var body: some View {
        let f = frames
        let size = CGSize(width: pad * 2 + 3 * w + 2 * cgap + 40, height: max(300, (f.values.map(\.maxY).max() ?? 0) + pad))
        ScrollView([.horizontal, .vertical]) {
            ZStack(alignment: .topLeading) {
                Canvas { ctx, _ in
                    for x in items { for u in x.uses {
                        guard let a = f[x.id], let b = f[u] else { continue }
                        let hot = selected == x.id || selected == u
                        var p = Path()
                        let s = CGPoint(x: a.maxX, y: a.midY)
                        if a.minX == b.minX {  // same column: bulge out to the right
                            let e = CGPoint(x: b.maxX, y: b.midY), bulge = 60 + abs(a.midY - b.midY) / 4
                            p.move(to: s); p.addCurve(to: e, control1: CGPoint(x: s.x + bulge, y: s.y), control2: CGPoint(x: e.x + bulge, y: e.y))
                        } else {
                            let e = CGPoint(x: b.minX, y: b.midY), d = (e.x - s.x) / 2
                            p.move(to: s); p.addCurve(to: e, control1: CGPoint(x: s.x + d, y: s.y), control2: CGPoint(x: e.x - d, y: e.y))
                        }
                        ctx.stroke(p, with: .color(hot ? Theme.accent : Theme.secondary), lineWidth: 1.5)
                    } }
                }
                .frame(width: size.width, height: size.height)
                ForEach(Array(kinds.enumerated()), id: \.offset) { c, k in
                    Text(k.rawValue.capitalized + "s").font(.ui(.body)).foregroundStyle(Theme.secondary)
                        .frame(width: w, alignment: .leading)
                        .offset(x: pad + CGFloat(c) * (w + cgap), y: pad)
                }
                ForEach(items) { i in
                    if let r = f[i.id] { node(i).offset(x: r.minX, y: r.minY) }
                }
            }
            .frame(width: size.width, height: size.height, alignment: .topLeading)
        }
        .frame(height: 360)
        .background(Theme.bg)
        .overlay(RoundedRectangle(cornerRadius: Radius.l).stroke(Theme.line, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: Radius.l))
    }

    private func node(_ i: ClaudeItem) -> some View {
        Button { selected = selected == i.id ? nil : i.id } label: {
            VStack(alignment: .leading, spacing: Space.xs) {
                Text(i.name).font(.mono(.large, .semibold)).foregroundStyle(Theme.primary).lineLimit(1)
                Text(i.model.isEmpty ? i.kind.rawValue : i.kind.rawValue + " · " + i.model)
                    .font(.ui(.body)).foregroundStyle(Theme.secondary).lineLimit(1)
            }
            .padding(Space.m).frame(width: w, height: h, alignment: .leading)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: Radius.l))
            .overlay(RoundedRectangle(cornerRadius: Radius.l).stroke(i.color, lineWidth: 1))
            .opacity(linked(i) ? 1 : 0.35)
        }
        .buttonStyle(TileStyle(radius: Radius.l))
    }
}
