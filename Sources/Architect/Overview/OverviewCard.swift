import SwiftUI

/// One block of the Overview: a heading with a count that opens the tab behind it (if any), and its rows.
struct OverviewCard<Rows: View>: View {
    let title: String
    let count: Int
    var open: (() -> Void)?
    @ViewBuilder let rows: Rows

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Button { open?() } label: {
                HStack(spacing: 8) {
                    Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.primary)
                    if count > 0 { Text("\(count)").font(.system(size: 12)).foregroundStyle(Theme.secondary) }
                    Spacer()
                    if open != nil { Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(Theme.secondary) }
                }
                .padding(.horizontal, 10).frame(height: 30).hoverRow()
            }
            .buttonStyle(.plain).allowsHitTesting(open != nil)
            rows
        }
        .padding(8).frame(maxWidth: .infinity, alignment: .topLeading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.line, lineWidth: 1).allowsHitTesting(false))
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
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: icon).font(.system(size: 10)).foregroundStyle(tint).frame(width: 14)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 12.5)).foregroundStyle(Theme.terminalText)
                    if !detail.isEmpty { Text(detail).font(.system(size: 11)).foregroundStyle(Theme.secondary) }
                }
                .lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 8)
                if !note.isEmpty { Text(note).font(.system(size: 11)).foregroundStyle(Theme.secondary).fixedSize() }
            }
            .padding(.horizontal, 10).padding(.vertical, 5).hoverRow()
        }
        .buttonStyle(.plain).help(title).allowsHitTesting(open != nil)
    }
}
