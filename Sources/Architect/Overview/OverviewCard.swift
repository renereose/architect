import SwiftUI

/// One block of the Overview: a heading with a count that opens the tab behind it (if any), and its rows.
struct OverviewCard<Rows: View>: View {
    let title: String
    let count: Int
    var open: (() -> Void)?
    @ViewBuilder let rows: Rows

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xxs) {
            Button { open?() } label: {
                HStack(spacing: Space.m) {
                    Text(title).font(.ui(.large, .semibold)).foregroundStyle(Theme.primary)
                    if count > 0 { Text("\(count)").font(.ui(.body)).foregroundStyle(Theme.secondary) }
                    Spacer()
                    if open != nil { Image(systemName: "chevron.right").font(.ui(.tiny, .semibold)).foregroundStyle(Theme.secondary) }
                }
                .padding(.horizontal, Space.m).frame(height: Height.control)
            }
            .buttonStyle(RowStyle()).allowsHitTesting(open != nil)
            rows
        }
        .padding(Space.m).frame(maxWidth: .infinity, alignment: .topLeading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Radius.l))
        .overlay(RoundedRectangle(cornerRadius: Radius.l).strokeBorder(Theme.line, lineWidth: 1).allowsHitTesting(false))
    }
}

/// A line in an OverviewCard, clickable when it has something to open: colored icon, text with an optional second line, and a note on the right.
struct OverviewRow: View {
    let icon: String
    let tint: Color
    let title: String
    var detail = ""
    var note = ""
    var open: (() -> Void)?

    var body: some View {
        Button { open?() } label: {
            HStack(alignment: .firstTextBaseline, spacing: Space.m) {
                Image(systemName: icon).font(.ui(.tiny)).foregroundStyle(tint).frame(width: 14)
                VStack(alignment: .leading, spacing: Space.xxs) {
                    Text(title).font(.ui(.body)).foregroundStyle(Theme.terminalText)
                    if !detail.isEmpty { Text(detail).font(.ui(.caption)).foregroundStyle(Theme.secondary) }
                }
                .lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 8)
                if !note.isEmpty { Text(note).font(.ui(.caption)).foregroundStyle(Theme.secondary).fixedSize() }
            }
            .padding(.horizontal, Space.m).padding(.vertical, Space.xs)
        }
        .buttonStyle(RowStyle()).help(title).allowsHitTesting(open != nil)
    }
}
