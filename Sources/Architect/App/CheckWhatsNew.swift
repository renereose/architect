import Foundation

extension Check {
    /// Reading the changelog and choosing what "What's new" shows; also that this checkout's CHANGELOG.md reads.
    static func whatsNew() -> String? {
        typealias R = WhatsNewRules
        let sample = """
        # Changelog

        Intro text that belongs to no version.

        ## [Unreleased]

        - Not out yet.

        ## [0.4.0] - 2027-01-10

        ### Added

        - A thing, see [docs/X.md](docs/X.md#part)
          that wraps onto a second line.
        - A [web link](https://example.com) and an [anchor](#top).

        ## [0.3.1] - 2026-12-18

        Coming from 0.3.0: quit first
        and then replace.

        * Star bullet.

        ## 0.3.0

        - Plain heading.

        [Unreleased]: https://github.com/renereose/architect/compare/v0.4.0...HEAD
        [0.4.0]: https://github.com/renereose/architect/compare/v0.3.1...v0.4.0
        """
        let e = R.parse(sample)
        guard e.map(\.version) == ["0.4.0", "0.3.1", "0.3.0"] else { return "versions were \(e.map(\.version))" }
        if e[0].date != "2027-01-10" || e[2].date != "" { return "dates were \(e.map(\.date))" }
        let first: [R.Block] = [
            .heading("Added"),
            .bullet("A thing, see [docs/X.md](https://github.com/renereose/architect/blob/v0.4.0/docs/X.md#part) that wraps onto a second line."),
            .bullet("A [web link](https://example.com) and an [anchor](#top)."),
        ]
        if e[0].blocks != first { return "0.4.0 blocks were \(e[0].blocks)" }
        if e[1].blocks != [.paragraph("Coming from 0.3.0: quit first and then replace."), .bullet("Star bullet.")] { return "0.3.1 blocks were \(e[1].blocks)" }
        if e[2].blocks != [.bullet("Plain heading.")] { return "link lines were read as text: \(e[2].blocks)" }
        if R.absolute("[a](../docs/A.md) [b](./B.md)", base: "X/") != "[a](X/docs/A.md) [b](X/B.md)" { return "relative links with ../ and ./" }

        func shown(_ running: String?, _ last: String?, new: Bool = false) -> [String] { R.toShow(e, running: running, lastSeen: last, isNew: new).map(\.version) }
        if shown("0.4.0", "0.3.0") != ["0.4.0", "0.3.1"] { return "0.3.0 to 0.4.0 showed \(shown("0.4.0", "0.3.0"))" }
        if shown("0.4.0", "0.3.1") != ["0.4.0"] { return "one step showed \(shown("0.4.0", "0.3.1"))" }
        if shown("0.3.1", "0.2.0") != ["0.3.1", "0.3.0"] { return "a version newer than the running one was shown" }
        if !shown("0.4.0", "0.4.0").isEmpty || !shown("0.3.1", "0.4.0").isEmpty { return "same version or a downgrade showed notes" }
        if !shown("0.4.0", nil, new: true).isEmpty || !shown(nil, "0.3.0").isEmpty { return "a first run or a build without a version showed notes" }
        if shown("0.4", nil) != ["0.4.0"] { return "data from before the feature should get the running version only" }
        if !shown("0.5.0", "0.4.0").isEmpty { return "a version missing from the changelog showed others" }
        if R.history(e, running: "0.3.1").map(\.version) != ["0.3.1", "0.3.0"] || R.history(e, running: nil).count != 3 { return "history" }

        guard let real = WhatsNew.changelog() else { return "CHANGELOG.md not found" }
        let versions = R.parse(real)
        guard versions.contains(where: { $0.version == "0.1.0" }), versions.allSatisfy({ !$0.blocks.isEmpty }) else { return "CHANGELOG.md has a version without notes" }
        return nil
    }
}
