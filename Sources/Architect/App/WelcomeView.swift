import SwiftUI

/// The first-run wizard: theme, Claude Code, projects. Every choice applies at once and is in Settings or the sidebar
/// later, so it can be left at any step. Help > Welcome to Architect opens it again.
struct WelcomeView: View {
    @EnvironmentObject private var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var step = 0
    @State private var picking = false
    /// Only the ones added here are listed, with a button to take them back.
    @State private var added: [Project.ID] = []

    private static let steps = [
        ("Pick a theme", "It colors the app, the terminals and the code editor. Make your own later in Settings (⌘,)."),
        ("Work with Claude Code", "Architect is made to run next to it."),
        ("Add your projects", "Each folder gets its own terminals, tasks, code editor and browser."),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(Self.steps[step].0).font(.system(size: 20, weight: .semibold)).foregroundStyle(Theme.primary)
            Text(Self.steps[step].1).font(.system(size: 13)).foregroundStyle(Theme.secondary).padding(.top, 4)
            Group {
                switch step {
                case 0: themes
                case 1: ConnectClaudeView()
                default: projects
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).padding(.top, 22)
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    ForEach(Self.steps.indices, id: \.self) { Circle().fill($0 == step ? Theme.accent : Theme.selected).frame(width: 7, height: 7) }
                }
                .accessibilityElement().accessibilityLabel("Step \(step + 1) of \(Self.steps.count)")
                Spacer()
                if step == 0 { Button("Skip") { dismiss() }.keyboardShortcut(.cancelAction) } else { Button("Back") { step -= 1 } }
                let last = step == Self.steps.count - 1
                Button(last ? "Start" : "Next") { if last { dismiss() } else { step += 1 } }
                    .buttonStyle(ArchButton(primary: true)).keyboardShortcut(.defaultAction)
            }
            .buttonStyle(ArchButton())
        }
        .padding(28)
        .frame(width: 620, height: 470)
        .background(Theme.bg)
        .fileImporter(isPresented: $picking, allowedContentTypes: [.folder], allowsMultipleSelection: true) { result in
            guard case .success(let urls) = result else { return }
            for url in urls where !store.projects.contains(where: { $0.path == url.path }) { added.append(store.addProject(at: url)) }
        }
    }

    private var themes: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14), count: 3), spacing: 14) {
            ForEach(Palette.builtIn) { p in
                let on = p.id == Preferences.shared.current.id
                Button { Preferences.shared.select(p) } label: {
                    VStack(spacing: 7) {
                        sample(p).overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(on ? Theme.accent : Theme.line, lineWidth: on ? 2 : 1))
                        Text(p.name).font(.system(size: 12, weight: on ? .semibold : .regular)).foregroundStyle(on ? Theme.primary : Theme.secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityLabel(p.name).accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }

    /// The window in small: sidebar, and a panel with a few lines of code.
    private func sample(_ p: Palette) -> some View {
        func bar(_ slot: Palette.Slot, _ width: CGFloat) -> some View { Capsule().fill(Color(hex: p[slot])).frame(width: width, height: 5) }
        return HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 7) { bar(.accent, 24); bar(.secondary, 30); bar(.secondary, 20) }.padding(.top, 9)
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 5) { bar(.keyword, 18); bar(.text, 34) }
                HStack(spacing: 5) { bar(.type, 26); bar(.string, 30) }
                HStack(spacing: 5) { bar(.number, 12); bar(.comment, 48) }
            }
            .padding(9).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color(hex: p[.bg]), in: RoundedRectangle(cornerRadius: 6))
        }
        .padding(8).frame(height: 88)
        .background(Color(hex: p[.window]), in: RoundedRectangle(cornerRadius: 9))
    }

    private var projects: some View {
        VStack(alignment: .leading, spacing: 8) {
            ScrollView {
                VStack(spacing: 6) {
                    ForEach(store.projects.filter { added.contains($0.id) }) { p in
                        HStack(spacing: 8) {
                            Image(systemName: "folder.fill").foregroundStyle(Theme.secondary)
                            Text(p.name).font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.primary)
                            Text(p.path.abbreviatingHome).font(.system(size: 12)).foregroundStyle(Theme.secondary).lineLimit(1).truncationMode(.middle)
                            Spacer(minLength: 0)
                            IconButton("xmark", "Take \(p.name) off the list") { added.removeAll { $0 == p.id }; store.removeProject(p.id) }
                        }
                        .padding(.leading, 10).padding(.trailing, 4).frame(height: 34)
                        .background(Theme.card, in: RoundedRectangle(cornerRadius: 7))
                    }
                }
            }
            .overlay {
                if added.isEmpty {
                    Text("No folders added yet. You can also do this later with + in the sidebar.").font(.system(size: 13)).foregroundStyle(Theme.secondary)
                }
            }
            Button("Add folders…") { picking = true }.buttonStyle(ArchButton())
        }
        .padding(.bottom, 14)
    }
}
