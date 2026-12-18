import SwiftUI

/// Text that, when it does not fit in `lines`, ends at a whole word with an ellipsis instead of inside a word: the
/// longest of a few word-boundary cuts that fits is shown. Markdown is drawn as `TaskText.markdown` does.
struct WordCutText: View {
    let text: String
    var lines = 1
    var markdown = false

    var body: some View {
        let cuts = [text] + [140, 110, 85, 65, 48, 34, 22, 12].filter { $0 < text.count }.map { TaskText.preview(text, limit: $0) }
        ViewThatFits(in: lines == 1 ? .horizontal : .vertical) {
            ForEach(Array(cuts.enumerated()), id: \.offset) { _, cut in
                (markdown ? Text(TaskText.markdown(cut)) : Text(cut)).fixedSize(horizontal: lines == 1, vertical: lines > 1)
            }
            Text(cuts.last ?? text).lineLimit(lines)
        }
        .modifier(Cap(height: lines > 1 ? Theme.points(.body) * 1.3 * CGFloat(lines) + 2 : nil))
        .accessibilityLabel(text)
    }
}

/// Offers its content at most `height` and takes the height the content then wants, where a frame would keep all of it.
private struct Cap: ViewModifier {
    let height: CGFloat?

    func body(content: Content) -> some View {
        if let height { CapLayout(height: height) { content } } else { content }
    }
}

private struct CapLayout: Layout {
    let height: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        subviews.first?.sizeThatFits(ProposedViewSize(width: proposal.width, height: height)) ?? .zero
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(width: bounds.width, height: height))
    }
}
