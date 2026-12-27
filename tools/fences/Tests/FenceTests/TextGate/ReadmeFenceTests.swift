// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension TextGate {
    /// What the readmes and their detail pages must say, and in both
    /// languages alike.
    @Suite struct ReadmeFenceTests {
        @Test("each readme is a landing page: short, and it links every detail page of its language")
        func theReadmesAreShortAndLinkTheirDetails() throws {
            let files = try Tree.shared.files(PublicTexts.readmes)
            Fence.eachFile(files, offenders: [
                files[0].appending(String(repeating: " word", count: 2_200)),
                files[1].replacing("](docs/privacy.de.md)", with: "]()"),
            ]) { file in
                let words = file.text.split(whereSeparator: { $0 == " " || $0 == "\n" }).count
                let german = file.path.hasSuffix(".de.md")
                var out = words > 2_200 ? ["\(words) words, a landing page holds 2,200"] : []
                for page in PublicTexts.detailPages where page.hasSuffix(".de.md") == german && !file.text.contains("](\(page))") {
                    out.append("does not link \(page)")
                }
                return out
            }
        }

        @Test("every detail page leads back to the readme of its language")
        func everyDetailPageLeadsBack() throws {
            let files = try Tree.shared.files(PublicTexts.detailPages)
            Fence.eachFile(files, offenders: [files[0].replacing("](../README.md)", with: "]()")]) { file in
                let readme = file.path.hasSuffix(".de.md") ? "../README.de.md" : "../README.md"
                return file.text.contains("](\(readme))") ? [] : ["does not link \(readme)"]
            }
        }

        /// The levels of the headings from `#` to `###` and the number of
        /// code fences.
        static func outline(of text: String) -> (headings: [Int], codeFences: Int) {
            var headings: [Int] = []
            var codeFences = 0
            for line in text.split(separator: "\n") {
                if line.hasPrefix("```") { codeFences += 1; continue }
                let level = line.prefix { $0 == "#" }.count
                if codeFences % 2 == 0, (1...3).contains(level), line.dropFirst(level).hasPrefix(" ") { headings.append(level) }
            }
            return (headings, codeFences)
        }

        /// The outline, not the wording: a section missing in one language is
        /// found, a heading translated wrongly is not.
        @Test("each public text carries the same outline in both languages: heading levels and code blocks")
        func theOutlinesAgree() throws {
            let files = try Tree.shared.files(PublicTexts.surface)
            let german = try files.at("README.de.md")
            try Fence.wholeSet(files, offenders: [german.appending("\n## More\n"), german.appending("\n```\nopen\n")]) { files in
                try files.filter { !$0.path.hasSuffix(".de.md") }.flatMap { file -> [String] in
                    let other = try files.at(file.path.replacingOccurrences(of: ".md", with: ".de.md"))
                    let (one, two) = (Self.outline(of: file.text), Self.outline(of: other.text))
                    var out: [String] = []
                    if one.headings.isEmpty { out.append("\(file.path) has no headings") }
                    if one.headings != two.headings { out.append("\(file.path) and \(other.path): \(one.headings) against \(two.headings)") }
                    if one.codeFences != two.codeFences || one.codeFences % 2 != 0 {
                        out.append("\(file.path) and \(other.path): code fences \(one.codeFences) against \(two.codeFences)")
                    }
                    return out
                }
            }
        }

        @Test("the outline reader leaves code blocks out and counts an open one")
        func theOutlineReader() {
            let full = Self.outline(of: "# A\n## B\n```text\n# not a heading\n```\n### C\n#### D\n")
            #expect(full.headings == [1, 2, 3] && full.codeFences == 2)
            #expect(Self.outline(of: "# A\n```text\nopen\n## B\n").codeFences == 1)
        }

        /// The deployed service is the Rust build. A text that names Python
        /// alone describes a service nobody runs; the claim is read as one
        /// statement, over line breaks and in either language.
        @Test("wherever a public text names the language of the service, it names the build that runs")
        func theDeployedBuildIsNamed() throws {
            let files = try Tree.shared.files(PublicTexts.surface)
            Fence.eachFile(files, offenders: [
                files[0].appending("\n- **A sync service.** Own repository,\n  standard library Python, one SQLite file.\n"),
                files[1].replacing("Rust", with: "schnell"),
            ]) { file in
                var out: [String] = []
                if PublicTexts.readmes.contains(file.path), !file.text.contains("Rust") { out.append("does not say what is deployed") }
                for statement in PublicTexts.statements(in: file.text) where statement.contains("Python") && !statement.contains("Rust") {
                    out.append("names Python without the build that runs: \(statement.prefix(80))")
                }
                return out
            }
        }

        @Test("each readme names the public addresses of service, source and community")
        func theAddressesAreNamed() throws {
            let files = try Tree.shared.files(PublicTexts.readmes)
            Fence.eachFile(files, offenders: files.map { $0.replacing("https://github.com/maer-lzs/maer-sync", with: "https://example.org") }) { file in
                ["https://github.com/maer-lzs/maer-sync", "https://github.com/maer-lzs/maer>", "https://www.reddit.com/r/maer_fm/"]
                    .filter { !file.text.contains($0) }.map { "does not name \($0)" }
            }
        }

        @Test("no public text names the host a stranger cannot reach")
        func noPrivateHost() throws {
            let files = try Tree.shared.files(PublicTexts.surface)
            let host = "git.lschroeder" + ".eu"
            Fence.eachFile(files, offenders: [files[0].appending("https://\(host)/x")]) { $0.text.contains(host) ? ["names \(host)"] : [] }
        }

        private static let formerHost = Pattern(#"(?i)codeberg\.org"#)

        @Test("no address of the former host in the app, the readmes, the documents and the site")
        func noFormerHost() throws {
            let files = try Tree.shared.files(PublicTexts.readmes + ["LICENSE-ADDITIONAL-TERMS"])
                + Tree.shared.files(in: ["Sources", "docs", "site"],
                                    extensions: ["swift", "md", "xcstrings", "plist", "html", "js", "css", "json", "svg"])
            let page = try files.at("site/l/l.js")
            Fence.eachFile(files, offenders: [page.appending("https://Codeberg" + ".org/x")]) {
                Self.formerHost.isFound(in: $0.text) ? ["names the former host"] : []
            }
        }

        /// What travels where is said in both languages: the short section of
        /// the German readme and the full ones on the detail pages.
        @Test("the privacy sections name the sync service and both carriers of iCloud", arguments: [
            ("README.de.md", "## Privatsphäre", ["Sync-Dienst"]),
            ("docs/privacy.de.md", "## Privatsphäre", ["Sync-Dienst", "CloudKit", "Schlüsselwert-Speicher"]),
            ("docs/privacy.md", "## Privacy", ["CloudKit", "key-value store"]),
        ])
        func thePrivacySections(path: String, heading: String, terms: [String]) throws {
            let file = try Tree.shared.file(path)
            Fence.eachFile([file], offenders: terms.map { file.replacing($0, with: "") } + [file.replacing(heading, with: "## Other")]) { file in
                guard let section = PublicTexts.section(heading, in: file.text) else { return ["has no section \(heading)"] }
                return terms.filter { !section.contains($0) }.map { "\(heading) does not name \($0)" }
            }
        }

        /// Where a server refuses the first form of the question, the app asks
        /// a second time, so the pages do not say how often.
        @Test("the privacy pages do not promise that the end of an address is asked only once", arguments: [
            ("docs/privacy.de.md", "fragt die App, wo er endet", "fragt die App einmal, wo er endet"),
            ("docs/privacy.md", "the app asks where it ends", "the app asks once where it ends"),
        ])
        func theEndIsNotAskedOnce(path: String, said: String, promised: String) throws {
            let file = try Tree.shared.file(path)
            Fence.eachFile([file], offenders: [file.appending(promised), file.replacing(said, with: "")]) { file in
                let times = file.text.components(separatedBy: said).count - 1
                return (file.text.contains(promised) ? ["says: \(promised)"] : [])
                    + (times == 2 ? [] : ["says \(times) times, not twice: \(said)"])
            }
        }
    }

    /// The guides and the feature pages.
    @Suite struct GuidePageFenceTests {
        @Test("the guide for one address at home and away stands in three languages")
        func theHomeAndAwayGuide() throws {
            let files = try Tree.shared.files(["", ".de", ".fr"].map { "docs/home-and-away\($0).md" })
            Fence.eachFile(files, offenders: files.map { $0.replacing("WireGuard", with: "") }) { file in
                ["Tailscale", "WireGuard"].filter { !file.text.contains($0) }.map { "does not name \($0)" }
            }
        }

        /// The limit of the boost in whole decibels, read from the rule.
        static func boost(in source: TreeFile) -> Int? {
            source.code.firstMatch(of: #/static let gainLimit: Double = ([0-9.]+)/#)
                .flatMap { Double($0.output.1) }.map { Int((20 * log10($0)).rounded()) }
        }

        @Test("both feature pages name the volume boost the app can give")
        func theBoost() throws {
            let source = "Sources/Models/SoundCore.swift"
            let files = try Tree.shared.files([source, "docs/features.md", "docs/features.de.md"])
            try Fence.wholeSet(files, offenders: [files[0].replacing("gainLimit: Double = 2", with: "gainLimit: Double = 4"),
                                                  files[1].appending("up to 10 dB")]) { files in
                guard let boost = Self.boost(in: try files.at(source)) else { return ["the limit of the boost was not read"] }
                var out: [String] = []
                for (path, words) in [("docs/features.md", "volume boost of up to \(boost) dB"), ("docs/features.de.md", "Verstärkung bis \(boost) dB")] {
                    let text = try files.at(path).text
                    if !text.contains(words) { out.append("\(path) does not say: \(words)") }
                    if text.contains("10 dB") { out.append("\(path) names the bound of preset and boost together") }
                }
                return out
            }
        }
    }
}
