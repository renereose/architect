import Foundation

extension Check {
    /// The pure parts of the update check; nothing here touches the network.
    static func updates() -> String? {
        typealias R = UpdateRules
        for (tag, running, newer) in [("v0.10.0", "0.9.1", true), ("0.10.0", "0.9.1", true), ("0.3", "0.3.0", false), ("0.3.0", "0.3", false),
                                      ("v0.3.1", "0.3", true), ("0.2.9", "0.3.0", false), ("1.2.3.4", "1.2.3", true), ("1.2.3", "1.2.3.4", false),
                                      ("garbage", "0.1.0", false), ("0.2.0", "garbage", false), ("1.x", "0.1", false), ("", "0.1", false), ("v", "0.1", false)]
        where R.isNewer(tag, than: running) != newer { return "isNewer(\(tag), \(running)) should be \(newer)" }

        func sample(tag: String = "v0.3.0", draft: Bool = false, pre: Bool = false, assets: String? = nil) -> Data {
            Data("""
            {"url":"https://api.github.com/repos/renereose/architect/releases/1","html_url":"https://github.com/renereose/architect/releases/tag/\(tag)",
             "tag_name":"\(tag)","name":"Architect \(tag)","draft":\(draft),"prerelease":\(pre),"published_at":"2026-12-01T10:00:00Z",
             "assets":\(assets ?? """
             [{"name":"Architect-0.3.0-x86_64.zip","size":1,"browser_download_url":"https://github.com/renereose/architect/releases/download/v0.3.0/Architect-0.3.0-x86_64.zip"},
              {"name":"Architect-0.3.0-arm64.zip","size":52428800,"browser_download_url":"https://github.com/renereose/architect/releases/download/v0.3.0/Architect-0.3.0-arm64.zip"}]
             """),
             "body":"## What's new\\n\\n- **Updates** notice\\n- Fixes"}
            """.utf8)
        }
        guard let r = R.parse(sample()) else { return "a normal release did not parse" }
        if r.version != "0.3.0" { return "version was \(r.version)" }
        if r.zipName != "Architect-0.3.0-arm64.zip" || r.zip?.lastPathComponent != "Architect-0.3.0-arm64.zip" { return "the arm64 asset was not picked" }
        if r.page.absoluteString != "https://github.com/renereose/architect/releases/tag/v0.3.0" { return "page link was \(r.page)" }
        if !r.notes.contains("**Updates** notice") { return "notes lost" }
        if R.parse(sample(assets: "[]"))?.zip != nil { return "a release without an arm64 asset has no zip" }
        if R.parse(sample(draft: true)) != nil { return "a draft was not ignored" }
        if R.parse(sample(pre: true)) != nil { return "a prerelease was not ignored" }
        if R.parse(Data("{\"message\":\"Not Found\"}".utf8)) != nil || R.parse(Data("nope".utf8)) != nil { return "garbage parsed" }

        if !R.shouldShow(r, running: "0.2.0", skipped: nil) { return "a newer version was hidden" }
        if R.shouldShow(r, running: "0.3.0", skipped: nil) { return "the running version was shown" }
        if R.shouldShow(r, running: "0.2.0", skipped: "0.3.0") { return "a skipped version was shown" }
        guard let newer = R.parse(sample(tag: "v0.4.0")) else { return "v0.4.0 did not parse" }
        if !R.shouldShow(newer, running: "0.2.0", skipped: "0.3.0") { return "a version newer than the skipped one stayed hidden" }

        let now = Date(timeIntervalSince1970: 2_000_000_000)
        if !R.isDue(last: nil, now: now) { return "never checked is due" }
        if R.isDue(last: now.addingTimeInterval(-3600), now: now) { return "an hour ago is not due" }
        if R.isDue(last: now.addingTimeInterval(-86_400), now: now) { return "exactly a day is not yet more than a day" }
        if !R.isDue(last: now.addingTimeInterval(-86_401), now: now) { return "over a day ago is due" }
        return nil
    }
}
