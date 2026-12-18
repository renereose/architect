import SwiftUI

struct ConsolePanel: View {
    @ObservedObject var page: BrowserPage
    @Binding var project: Project
    @State private var added = false
    @State private var filter = Filter.all

    private enum Filter: String, CaseIterable {
        case all = "All", errors = "Errors", network = "Network"
        // A failed request counts as an error; its line still starts with the method.
        func shows(_ e: BrowserPage.Entry) -> Bool {
            switch self {
            case .all: true
            case .errors: e.kind == "error"
            case .network: e.kind == "net" || e.text.range(of: #"^[A-Z]+ \S+ (failed|\d{3} \d+ms)$"#, options: .regularExpression) != nil
            }
        }
    }

    private func look(_ kind: String) -> (icon: String, color: Color) {
        switch kind {
        case "error": ("xmark.circle.fill", Theme.error)
        case "warn": ("exclamationmark.triangle.fill", Theme.accent)
        case "net": ("arrow.up.arrow.down", Theme.secondary)
        default: ("chevron.right", Theme.terminalText)
        }
    }

    var body: some View {
        let rows = page.log.filter(filter.shows)
        let errors = page.log.contains { $0.kind == "error" }
        VStack(spacing: 0) {
            HStack(spacing: Space.xxs) {
                ForEach(Filter.allCases, id: \.self) { f in
                    Button { filter = f } label: {
                        Text(f.rawValue).font(.ui(.body, .medium))
                            .foregroundStyle(filter == f ? Theme.primary : Theme.secondary)
                            .padding(.horizontal, Space.m).frame(height: Height.control)
                    }
                    .buttonStyle(RowStyle(selected: filter == f)).accessibilityAddTraits(filter == f ? .isSelected : [])
                }
                Spacer()
                IconButton("trash", "Clear console", action: page.clear).disabled(page.log.isEmpty)
            }
            .padding(.horizontal, Space.m).frame(height: Height.bar).background(Theme.window)
            Rectangle().fill(Theme.line).frame(height: 1)
            if rows.isEmpty {
                EmptyState("text.alignleft", "Console messages and requests show up here.")
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(rows) { e in row(e).id(e.id) }
                        }
                        .textSelection(.enabled)
                    }
                    .onChange(of: rows.last?.id, initial: true) { _, id in if let id { proxy.scrollTo(id, anchor: .bottom) } }
                }
            }
            if errors {
                Rectangle().fill(Theme.line).frame(height: 1)
                HStack {
                    Button("Send last error to Tasks", action: send).buttonStyle(ArchButton(primary: true))
                    if added { Label("Added", systemImage: "checkmark").font(.ui(.body)).foregroundStyle(Theme.green) }
                    Spacer()
                }
                .padding(Space.m)
            }
        }
        .onChange(of: page.log.last?.id) { added = false }
    }

    private func row(_ e: BrowserPage.Entry) -> some View {
        let (icon, color) = look(e.kind)
        return HStack(alignment: .firstTextBaseline, spacing: Space.m) {
            Image(systemName: icon).font(.ui(.tiny)).foregroundStyle(color).frame(width: 12)
            Text(e.text).font(.mono(.caption)).foregroundStyle(color)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(e.at.formatted(date: .omitted, time: .standard)).font(.mono(.tiny)).foregroundStyle(Theme.secondary).fixedSize()
        }
        .padding(.horizontal, Space.m).padding(.vertical, Space.xs)
        .background(e.kind == "error" ? Theme.error.opacity(0.08) : .clear)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.line.opacity(0.6)).frame(height: 1) }
    }

    private func send() {
        guard let i = page.log.lastIndex(where: { $0.kind == "error" }) else { return }
        let err = page.log[i].text, title = BrowserScan.taskTitle(err)
        if !project.tasks.contains(where: { $0.title == title }) {
            let before = page.log[max(0, i - 15)..<i].map(\.text).joined(separator: "\n")
            project.tasks.append(TaskItem(title: title, status: .inbox, source: "From browser",
                detail: "Page: \(page.url?.absoluteString ?? "")\n\nError:\n\(err)\n\nConsole before it:\n\(before)"))
        }
        added = true
    }
}
