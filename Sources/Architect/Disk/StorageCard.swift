import SwiftUI

/// A rounded panel of the Storage sheet: title, optional subtitle and icon, an accessory and the total on the right, then content.
struct StorageCard<Accessory: View, Content: View>: View {
    let title: String
    var icon: String?
    var subtitle: String?
    var total: Int64?
    let accessory: Accessory
    let content: Content

    init(_ title: String, icon: String? = nil, subtitle: String? = nil, total: Int64? = nil,
         @ViewBuilder accessory: () -> Accessory, @ViewBuilder content: () -> Content) {
        self.title = title; self.icon = icon; self.subtitle = subtitle; self.total = total
        self.accessory = accessory(); self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            HStack(alignment: .firstTextBaseline, spacing: Space.m) {
                if let icon { Image(systemName: icon).foregroundStyle(Theme.accent).accessibilityHidden(true) }
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.ui(.large, .semibold)).foregroundStyle(Theme.primary).lineLimit(1)
                    if let subtitle { Text(subtitle).font(.ui(.caption)).foregroundStyle(Theme.secondary).lineLimit(1).truncationMode(.middle) }
                }
                Spacer(minLength: Space.m)
                accessory
                if let total {
                    Text(ByteCountFormatter.string(fromByteCount: total, countStyle: .file)).font(.mono(.body)).foregroundStyle(Theme.secondary)
                }
            }
            content
        }
        .padding(Space.xl)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Radius.l))
        .overlay(RoundedRectangle(cornerRadius: Radius.l).stroke(Theme.line, lineWidth: 1))
    }
}

extension StorageCard where Accessory == EmptyView {
    init(_ title: String, icon: String? = nil, subtitle: String? = nil, total: Int64? = nil, @ViewBuilder content: () -> Content) {
        self.init(title, icon: icon, subtitle: subtitle, total: total, accessory: { EmptyView() }, content: content)
    }
}
