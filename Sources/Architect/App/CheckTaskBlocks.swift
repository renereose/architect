extension Check {
    /// The description's block split on a fixed text, and text that must not crash it.
    static func taskBlocks() -> String? {
        let text = "Intro line\nsecond line\n## Heading\n- a\n- b\n1. one\n2. two\n> quoted\n```\ncode\n\n- not a list\n```\n*bold* end"
        let want: [TaskBlock] = [
            .paragraph("Intro line\nsecond line"), .heading(2, "Heading"), .list(ordered: false, start: 1, ["a", "b"]),
            .list(ordered: true, start: 1, ["one", "two"]), .quote("quoted"), .code("code\n\n- not a list"), .paragraph("*bold* end"),
        ]
        let got = TaskText.blocks(text)
        if got != want { return "blocks of the fixed text were \(got)" }
        if TaskText.blocks("```\nopen\n- x") != [.code("open\n- x")] { return "an unclosed fence did not run to the end" }
        if !TaskText.blocks("").isEmpty { return "empty text gave blocks" }
        if TaskText.blocks("-no space\n2026. Then") != [.paragraph("-no space\n2026. Then")] { return "prose was taken for a list" }
        if TaskText.blocks("1. one\n\n2. two\n\n3. three").compactMap({ b -> Int? in if case .list(_, let n, _) = b { return n }; return nil }) != [1, 2, 3] {
            return "typed list numbers were lost across blank lines"
        }
        if TaskText.blocks("3. three\n4. four") != [.list(ordered: true, start: 3, ["three", "four"])] { return "a list not starting at 1 was renumbered" }
        if TaskText.blocks("Run\n```swift build```\nthen check\n- x") != [.paragraph("Run\n```swift build```\nthen check"), .list(ordered: false, start: 1, ["x"])] {
            return "inline code on a backtick line was taken for a fence"
        }
        if TaskText.blocks("1. one\n   - a\n2. two") != [.list(ordered: true, start: 1, ["one", "   a", "two"])] { return "a nested item cut the list" }
        if TaskText.blocks("  - a\n  - b") != [.list(ordered: false, start: 1, ["  a", "  b"])] { return "indented items were not a list" }
        if TaskText.blocks("- run\n  ```\n  - not a list\n  swift build\n  ```") != [.list(ordered: false, start: 1, ["run"]), .code("- not a list\nswift build")] {
            return "an indented fence was not a code block"
        }
        if TaskText.blocks("- keep the key\n  so a retry is safe\n- log it") != [.list(ordered: false, start: 1, ["keep the key\nso a retry is safe", "log it"])] {
            return "a wrapped list item was torn apart"
        }
        if TaskText.blocks("1. one\n   1. sub a\n   2. sub b\n2. two") != [.list(ordered: true, start: 1, ["one", "   1. sub a", "   2. sub b", "two"])] {
            return "nested numbers were lost"
        }
        if TaskText.blocks("- a\n\t- b\n\t\t- c\n\twrapped") != [.list(ordered: false, start: 1, ["a", "    b", "        c\nwrapped"])] { return "items indented with tabs" }
        if TaskText.blocks("- run\n\t```\n\tmake\n\t```\n```\n\tall:\n```") != [.list(ordered: false, start: 1, ["run"]), .code("make"), .code("\tall:")] { return "tabs around code" }
        if TaskText.blocks("- a\r\n- b\r\n\r\nend") != [.list(ordered: false, start: 1, ["a", "b"]), .paragraph("end")] { return "Windows line ends" }
        if TaskText.blocks("> a\n>\n> b") != [.quote("a\n\nb")] { return "an empty line in a quote" }
        if TaskText.blocks("-  a\n1.  b") != [.list(ordered: false, start: 1, ["a"]), .list(ordered: true, start: 1, ["b"])] { return "two spaces after a marker" }
        return nil
    }
}
