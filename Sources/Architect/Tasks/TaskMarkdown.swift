import SwiftUI

/// One block of a task description: what `TaskText.blocks` splits it into and `TaskMarkdownView` draws.
enum TaskBlock: Equatable {
    case paragraph(String)
    case heading(Int, String)
    case list(ordered: Bool, start: Int, [String])
    case quote(String)
    case code(String)
}

extension TaskText {
    /// Splits text into blocks by line: fences, `#` headings, `- `, `* ` and `1. ` items, `> ` quotes, paragraphs.
    /// Items and fences may be indented, with spaces or tabs (to the next multiple of 4); an indented item keeps its
    /// leading spaces and is drawn nested.
    /// An unclosed fence runs to the end. Blank lines separate blocks.
    static func blocks(_ text: String) -> [TaskBlock] {
        var out: [TaskBlock] = []
        var para: [String] = [], quote: [String] = [], items: [String] = [], code: [String] = []
        var ordered = false, start = 1, inCode = false, fenceIndent = 0, base = 0
        func flush() {
            if !para.isEmpty { out.append(.paragraph(para.joined(separator: "\n"))); para = [] }
            if !quote.isEmpty { out.append(.quote(quote.joined(separator: "\n"))); quote = [] }
            if !items.isEmpty { out.append(.list(ordered: ordered, start: start, items)); items = [] }
        }
        // CRLF is one Character in Swift, so splitting on "\n" alone would miss it.
        for sub in text.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false) {
            let line = inCode && fenceIndent == 0 ? String(sub) : spaced(sub)  // code at the margin keeps its tabs
            let indent = leading(line), bare = String(line.dropFirst(indent))
            if inCode {
                if bare.hasPrefix("```") { out.append(.code(code.joined(separator: "\n"))); code = []; inCode = false }
                else { code.append(String(line.dropFirst(min(indent, fenceIndent)))) }
            } else if bare.hasPrefix("```"), !bare.dropFirst(3).contains("`") {
                flush(); inCode = true; fenceIndent = indent
            } else if line.trimmingCharacters(in: .whitespaces).isEmpty {
                flush()
            } else if let hashes = line.prefix(while: { $0 == "#" }) as Substring?, (1...6).contains(hashes.count),
                      line.dropFirst(hashes.count).hasPrefix(" ") {
                flush(); out.append(.heading(hashes.count, line.dropFirst(hashes.count + 1).trimmingCharacters(in: .whitespaces)))
            } else if line == ">" || line.hasPrefix("> ") {
                if para.isEmpty == false || items.isEmpty == false { flush() }
                quote.append(String(line.dropFirst(2)))
            } else if let item = listItem(bare) {
                if !items.isEmpty && ordered != item.ordered && indent <= base { flush() } else if !para.isEmpty || !quote.isEmpty { flush() }
                if items.isEmpty { start = item.number; ordered = item.ordered; base = indent }
                let marker = item.ordered && indent > base ? "\(item.number). " : ""
                items.append(String(repeating: " ", count: indent) + marker + item.text)
            } else if indent > 0, !items.isEmpty {
                items[items.count - 1] += "\n" + bare
            } else {
                if !quote.isEmpty || !items.isEmpty { flush() }
                para.append(line)
            }
        }
        if inCode { out.append(.code(code.joined(separator: "\n"))) }
        flush()
        return out
    }

    static func leading(_ line: String) -> Int { line.prefix { $0 == " " }.count }

    /// The line with its leading tabs as spaces.
    private static func spaced(_ line: Substring) -> String {
        let lead = line.prefix { $0 == " " || $0 == "\t" }
        let width = lead.reduce(0) { n, c in c == "\t" ? (n / 4 + 1) * 4 : n + 1 }
        return String(repeating: " ", count: width) + line.dropFirst(lead.count)
    }

    static func listItem(_ line: String) -> (ordered: Bool, number: Int, text: String)? {
        if line.hasPrefix("- ") || line.hasPrefix("* ") { return (false, 1, String(line.dropFirst(2).drop(while: \.isWhitespace))) }
        let digits = line.prefix(while: \.isNumber)
        if !digits.isEmpty, digits.count <= 3, line.dropFirst(digits.count).hasPrefix(". ") {
            return (true, Int(digits) ?? 1, String(line.dropFirst(digits.count + 2).drop(while: \.isWhitespace)))
        }
        return nil
    }
}

/// A description drawn as blocks: headings, lists, quotes and code as views, inline markdown inside each.
struct TaskMarkdownView: View {
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            ForEach(Array(TaskText.blocks(text).enumerated()), id: \.offset) { _, block in row(block) }
        }
        .frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
    }

    @ViewBuilder private func row(_ block: TaskBlock) -> some View {
        switch block {
        case .paragraph(let s):
            inline(s)
        case .heading(let level, let s):
            Text(TaskText.markdown(s)).font(.ui(level <= 1 ? .title : .large, .bold))
        case .list(let ordered, let start, let items):
            VStack(alignment: .leading, spacing: Space.xxs) {
                let leads = items.map(TaskText.leading), base = leads.first ?? 0
                ForEach(Array(items.enumerated()), id: \.offset) { i, s in
                    let depth = Set(leads.filter { $0 > base && $0 <= leads[i] }).count, nested = depth > 0
                    let number = start + leads[..<i].filter { $0 <= base }.count
                    let typed = nested ? TaskText.listItem(s.trimmingCharacters(in: .whitespaces)).flatMap { $0.ordered ? $0 : nil } : nil
                    HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                        Text(typed.map { "\($0.number)." } ?? (ordered && !nested ? "\(number)." : "•")).font(.ui(.large)).monospacedDigit().foregroundStyle(Theme.secondary)
                        inline(typed?.text ?? s.trimmingCharacters(in: .whitespaces))
                    }
                    .padding(.leading, Space.xl * CGFloat(depth))
                }
            }
        case .quote(let s):
            HStack(spacing: Space.m) {
                Rectangle().fill(Theme.secondary).frame(width: 2)
                inline(s, Theme.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
        case .code(let s):
            Text(s).font(.mono(.body)).foregroundStyle(Theme.terminalText)
                .frame(maxWidth: .infinity, alignment: .leading).padding(Space.m)
                .background(Theme.inset, in: RoundedRectangle(cornerRadius: Radius.m))
                .overlay(RoundedRectangle(cornerRadius: Radius.m).strokeBorder(Theme.line, lineWidth: 1))
        }
    }

    private func inline(_ s: String, _ color: Color = Theme.terminalText) -> some View {
        Text(TaskText.markdown(s)).font(.ui(.large)).foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)  // else a long list item can be cut off with "…"
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
