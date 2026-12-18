import SwiftUI

/// What a tab or panel shows when it has nothing yet, or is still looking: an icon (a spinner while `loading`), one
/// line, and at most one action. Centered in the space it is given. Every tab uses it, so they all read alike.
struct EmptyState: View {
    let icon: String
    let text: String
    var loading = false
    var action: (title: String, run: () -> Void)?

    init(_ icon: String, _ text: String, loading: Bool = false, action: (String, () -> Void)? = nil) {
        self.icon = icon; self.text = text; self.loading = loading
        self.action = action.map { (title: $0.0, run: $0.1) }
    }

    var body: some View {
        VStack(spacing: Space.m) {
            Group {
                if loading { ProgressView().controlSize(.small) } else { Image(systemName: icon).font(.ui(.hero, .light)) }
            }
            .foregroundStyle(Theme.secondary).frame(height: Theme.points(.hero) + Space.xs)
            Text(text).font(.ui(.large)).foregroundStyle(Theme.secondary)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true).frame(maxWidth: 420)
            if let action {
                Button(action.title, action: action.run).buttonStyle(ArchButton(primary: true)).padding(.top, Space.xs)
            }
        }
        .padding(Space.xxl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
    }
}
