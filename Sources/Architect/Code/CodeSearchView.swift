import SwiftUI

/// ⇧⌘F: the panel that stands in for the file tree. Results are grouped by file; a click previews the file at the
/// match, Return (or a double click) keeps it, and the arrows move through the hits.
struct CodeSearchView: View {
    @EnvironmentObject private var code: CodeModel
    @ObservedObject var search: CodeSearchModel
    let root: String
    @FocusState private var focused: Bool

    var body: some View {
        let r = search.result
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Text("Search").font(.ui(.body, .semibold)).foregroundStyle(Theme.primary)
                Spacer(minLength: 4)
                IconButton("folder", "Back to the files") { code.searching = false }
            }
            .padding(.leading, Space.l).padding(.trailing, Space.s).frame(height: Height.bar)
            HStack(spacing: Space.xxs) {
                TextField("Find in files", text: $search.query)
                    .textFieldStyle(.plain).font(.ui(.body)).focused($focused)
                    .onSubmit { open(at: search.picked, preview: false) }
                    .onKeyPress(.downArrow) { search.move(1); return .handled }
                    .onKeyPress(.upArrow) { search.move(-1); return .handled }
                    .onKeyPress(.escape) { code.searching = false; return .handled }
                IconButton("textformat", "Match case", on: search.caseSensitive) { search.caseSensitive.toggle() }
                IconButton("asterisk", "Regular expression", on: search.regex) { search.regex.toggle() }
            }
            .padding(.leading, Space.m).padding(.trailing, Space.xs).frame(height: Height.control)
            .background(Theme.inset, in: RoundedRectangle(cornerRadius: Radius.m))
            .overlay(RoundedRectangle(cornerRadius: Radius.m).strokeBorder(focused ? Theme.focus : Theme.line))
            .padding(.horizontal, Space.m).padding(.bottom, Space.s)
            summary(r)
            Rectangle().fill(Theme.line).frame(height: 1)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(CodeSearch.grouped(r.hits), id: \.path) { group in
                            fileHeader(group.path, group.hits.count)
                            ForEach(group.hits) { row($0) }
                        }
                    }
                    .padding(.horizontal, Space.s).padding(.vertical, Space.xs)
                }
                .onChange(of: search.picked) { if r.hits.indices.contains(search.picked) { proxy.scrollTo(r.hits[search.picked].id) } }
            }
        }
        .panel()
        .onAppear { focused = true }
        .onChange(of: code.searchFocus) { focused = true }
        .onChange(of: search.query) { search.start(in: root) }
        .onChange(of: search.caseSensitive) { search.start(in: root) }
        .onChange(of: search.regex) { search.start(in: root) }
        .onChange(of: root) { search.start(in: root) }
    }

    @ViewBuilder private func summary(_ r: SearchResult) -> some View {
        let files = Set(r.hits.map(\.path)).count
        let text: String? = if let e = r.error { e }
            else if search.running && r.hits.isEmpty { "Searching…" }
            else if search.query.isEmpty { nil }
            else if r.hits.isEmpty { "No results" }
            else if r.capped { "The first \(r.hits.count) lines in \(files) \(files == 1 ? "file" : "files"). More exist: narrow the search." }
            else { "\(r.hits.count) \(r.hits.count == 1 ? "result" : "results") in \(files) \(files == 1 ? "file" : "files")" }
        if let text {
            Text(text).font(.ui(.caption)).foregroundStyle(r.error != nil ? Theme.error : r.capped ? Theme.accent : Theme.secondary)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, Space.l).padding(.bottom, Space.s)
        }
    }

    private func fileHeader(_ path: String, _ count: Int) -> some View {
        HStack(spacing: Space.s) {
            FileIcon(name: (path as NSString).lastPathComponent)
            Text((path as NSString).lastPathComponent).foregroundStyle(Theme.primary)
            Text((path as NSString).deletingLastPathComponent).foregroundStyle(Theme.secondary).truncationMode(.middle)
            Spacer(minLength: 4)
            Text("\(count)").foregroundStyle(Theme.secondary)
        }
        .font(.ui(.caption, .medium)).lineLimit(1).padding(.horizontal, Space.s).frame(height: Height.small).padding(.top, Space.xs)
    }

    private func row(_ hit: SearchHit) -> some View {
        let i = search.result.hits.firstIndex(of: hit) ?? 0  // ponytail: a scan per row; fine at the 2,000 cap
        return HStack(alignment: .firstTextBaseline, spacing: Space.m) {
            Text("\(hit.line)").font(.mono(.tiny)).foregroundStyle(Theme.secondary)
                .frame(minWidth: 26, alignment: .trailing)
            Text(highlighted(hit.text)).font(.mono(.caption)).lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Space.s).frame(height: Height.small)
        .hoverRow(selected: i == search.picked, radius: Radius.s)
        .contentShape(Rectangle())
        .keyRow(radius: Radius.s) { open(at: i, preview: true) }
        .simultaneousGesture(TapGesture(count: 2).onEnded { open(at: i, preview: false) })
        .id(hit.id)
    }

    /// The line without its indentation, the matches on a tinted background.
    private func highlighted(_ line: String) -> AttributedString {
        let lead = line.prefix { $0 == " " || $0 == "\t" }.utf16.count
        let text = String(line.dropFirst(line.prefix { $0 == " " || $0 == "\t" }.count).prefix(300))
        var out = AttributedString(text)
        out.foregroundColor = Theme.terminalText
        for m in CodeSearch.matches(search.query, in: line, caseSensitive: search.caseSensitive, regex: search.regex) {
            let local = NSRange(location: m.location - lead, length: m.length)
            guard local.location >= 0, let s = Range(local, in: text), let a = Range(s, in: out) else { continue }
            out[a].backgroundColor = Theme.accent.opacity(0.35)
            out[a].foregroundColor = Theme.primary
        }
        return out
    }

    private func open(at i: Int, preview: Bool) {
        let hits = search.result.hits
        guard hits.indices.contains(i) else { return }
        search.picked = i
        let first = CodeSearch.matches(search.query, in: hits[i].text, caseSensitive: search.caseSensitive, regex: search.regex).first
        code.open(hits[i], match: first ?? NSRange(location: 0, length: 0), in: root, preview: preview)
        if !preview { Task { try? await Task.sleep(for: .milliseconds(200)); code.editor.focus() } }
    }
}
