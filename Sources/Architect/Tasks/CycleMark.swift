import SwiftUI

/// The small cycle mark on a board card: an icon and the cycle's name. Finds the name through the store, because the
/// card is not given the project.
struct CycleMark: View {
    @EnvironmentObject private var store: Store
    let id: UUID?

    var body: some View {
        if let id, let name = store.projects.lazy.compactMap({ $0.cycle(id)?.name }).first {
            HStack(spacing: 2) {
                Image(systemName: "arrow.triangle.2.circlepath").font(.system(size: 9))
                Text(name).font(.system(size: 10)).lineLimit(1)
            }
            .foregroundStyle(Theme.secondary).help("Cycle: \(name)").accessibilityElement(children: .combine).accessibilityLabel("Cycle: \(name)")
        }
    }
}
