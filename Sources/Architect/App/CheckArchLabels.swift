import Foundation

extension Check {
    /// The demo graph from the screenshot, laid out by the real code: no two label boxes may intersect.
    static func archLabels() -> String? {
        func n(_ id: String) -> ArchNode { ArchNode(id: id) }
        func e(_ a: String, _ b: String, _ l: String) -> ArchEdge { ArchEdge(from: a, to: b, label: l) }
        let f = ArchFile(nodes: ["Storefront", "Checkout API", "Email worker", "Postgres", "Redis", "Stripe"].map(n),
                         edges: [e("Storefront", "Checkout API", "HTTPS"), e("Checkout API", "Postgres", "SQL"), e("Checkout API", "Postgres", "reads"),
                                 e("Checkout API", "Redis", "enqueues"), e("Email worker", "Redis", "consumes"), e("Checkout API", "Stripe", "charges")])
        let fr = ArchScan.frames(f).frames
        let edges = f.edges!, curves = edges.map { ArchScan.curve(fr[$0.from]!, fr[$0.to]!) }
        let sizes = edges.map { CGSize(width: CGFloat($0.label!.count) * 6.5 + 10, height: 17) }
        let pts = ArchScan.placeLabels(curves, sizes: sizes)
        let boxes = zip(pts, sizes).map { CGRect(x: $0.x - $1.width / 2, y: $0.y - $1.height / 2, width: $1.width, height: $1.height) }
        for i in boxes.indices { for j in boxes.indices where j > i && boxes[i].intersects(boxes[j]) {
            return "labels \(edges[i].label!) and \(edges[j].label!) overlap"
        } }
        let mid = ArchScan.placeLabels(curves, sizes: sizes.map { _ in .zero })
        return mid.count == curves.count ? nil : "label count"
    }
}
