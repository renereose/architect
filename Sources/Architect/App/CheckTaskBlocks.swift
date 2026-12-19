extension Check {
    /// The description's block split on a fixed text, and text that must not crash it.
    static func taskBlocks() -> String? {
        let text = "Intro line\nsecond line\n## Heading\n- a\n- b\n1. one\n2. two\n> quoted\n```\ncode\n\n- not a list\n```\n*bold* end"
        let want: [TaskBlock] = [
            .paragraph("Intro line\nsecond line"), .heading(2, "Heading"), .list(ordered: false, ["a", "b"]),
            .list(ordered: true, ["one", "two"]), .quote("quoted"), .code("code\n\n- not a list"), .paragraph("*bold* end"),
        ]
        let got = TaskText.blocks(text)
        if got != want { return "blocks of the fixed text were \(got)" }
        if TaskText.blocks("```\nopen\n- x") != [.code("open\n- x")] { return "an unclosed fence did not run to the end" }
        if !TaskText.blocks("").isEmpty { return "empty text gave blocks" }
        if TaskText.blocks("-no space\n2026. Then") != [.paragraph("-no space\n2026. Then")] { return "prose was taken for a list" }
        return nil
    }
}
