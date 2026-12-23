// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension TextGate {
    /// The page `/l/` on maer.fm, for a link without the app: what it reads,
    /// what it loads and what its head says. How it answers a link is
    /// witnessed by running its script.
    @Suite struct LinkPageFenceTests {
        private static let page = "site/l/index.html"
        private static let script = "site/l/l.js"
        private static let style = "site/l/l.css"
        private static let badges = ["site/l/app-store-badge-de.svg", "site/l/app-store-badge-en.svg"]
        private static let request = "fetch(address, { credentials: \"omit\", referrerPolicy: \"no-referrer\" })"
        /// The addresses the page may name: the app in the App Store, the
        /// pages of a track at its source, the card's picture, and the two
        /// schemes it checks an address against.
        private static let addresses: Set<String> = ["https://apps.apple.com/app/id6799687154", "https://www.jamendo.com/track/",
                                                     "https://archive.org/details/", "https://maer.fm/l/maer-card.png", "https://", "http://"]

        private static func parts() throws -> [TreeFile] { try Tree.shared.files([page, script, style]) }

        private static func count(_ needle: String, in text: String) -> Int { text.components(separatedBy: needle).count - 1 }

        /// What stands after each occurrence of `lead`, up to `end`.
        private static func values(after lead: String, upTo end: Character, in text: String) -> [String] {
            text.components(separatedBy: lead).dropFirst().map { String($0.prefix { $0 != end }) }
        }

        private static func planted(_ old: String, _ new: String, in path: String) throws -> TreeFile {
            let file = try Tree.shared.file(path)
            try #require(file.text.contains(old), "the page no longer holds the place of the offender: \(old)")
            return file.replacing(old, with: new)
        }

        @Test("the page reads only the part after the #, asks only the link's feed, and stores nothing")
        func thePageReadsOnlyTheFragment() throws {
            let never = ["XMLHttpRequest", "WebSocket", "EventSource", "sendBeacon", "import(", "document.cookie", "localStorage",
                         "sessionStorage", "indexedDB", "window.open", "target", "innerHTML", "outerHTML", "insertAdjacentHTML",
                         "document.write", "eval(", "new Function"]
            let guarded = "if ((link.k === \"s\" || link.k === \"e\") && link.f.indexOf(\"https://\") === 0) {"
            let needed = [("location.hash", "the page does not read the fragment"),
                          ("addEventListener(\"hashchange\"", "a second link in the same tab shows the first one's content"),
                          (Self.request, "the feed is asked with cookies or a referrer"),
                          (guarded, "the page asks an address that is no https feed"),
                          ("readFeed(link.f)", "the page asks another address than the link's feed"),
                          ("new DOMParser().parseFromString(html, \"text/html\")", "a description reaches the page as HTML"),
                          ("return doc.body.textContent", "a description reaches the page as HTML")]
            try Fence.wholeSet(Self.parts(), offenders: [
                try Self.planted("credentials: \"omit\"", "credentials: \"include\"", in: Self.script),
                try Self.planted(guarded, "if (link.k === \"s\") {", in: Self.script),
                try Self.planted("readFeed(link.f)", "readFeed(link.a)", in: Self.script),
                try Tree.shared.file(Self.script).appending("\nfetch(\"/count\");\n"),
                try Tree.shared.file(Self.script).appending("\nlocalStorage.setItem(\"seen\", \"1\");\n"),
            ]) { files in
                let js = try files.at(Self.script).text
                let all = files.map(\.text).joined(separator: "\n")
                var found = never.filter { all.contains($0) }.map { "the page asks or writes where it must not: \($0)" }
                found += needed.filter { !js.contains($0.0) }.map(\.1)
                if Self.count("fetch(", in: js) != 1 || Self.count("readFeed(", in: js) != 2 { found.append("the page asks more than the one feed") }
                return found
            }
        }

        @Test("the page loads only its own script and style, runs nothing inline, and names no foreign address")
        func thePageLoadsNothingFromElsewhere() throws {
            let never = ["<iframe", "<object", "<embed", "<source", "@import", "url(", "srcdoc", "srcset", "new image", "unsafe-inline"]
            let inline = ["<style", " style=", " onload=", " onerror=", " onclick=", "javascript:"]
            let policy = "content=\"default-src 'none'; script-src 'self'; style-src 'self'; img-src 'self' https:; media-src https:; connect-src https:; base-uri 'none'; form-action 'none'\""
            let needed = ["<script src=\"/l/l.js\"></script>", "<link rel=\"stylesheet\" href=\"/l/l.css\">", policy,
                          "<meta name=\"referrer\" content=\"no-referrer\">", "preload=\"none\""]
            let builds: Set<String> = ["\"li\"", "row.page ? \"a\" : \"div\"", "\"div\"", "\"p\"", "\"span\"", "\"button\"", "\"a\""]
            try Fence.wholeSet(Self.parts(), offenders: [
                try Self.planted("</main>", "</main><script src=\"https://cdn.example/x.js\"></script>", in: Self.page),
                try Self.planted("<main>", "<main onclick=\"x()\">", in: Self.page),
                try Self.planted("script-src 'self'", "script-src 'self' https:", in: Self.page),
                try Self.planted("preload=\"none\"", "preload=\"auto\"", in: Self.page),
                try Self.planted("createElement(\"li\")", "createElement(\"img\")", in: Self.script),
                try Tree.shared.file(Self.style).appending("\n.x { background: url(/x.png); }\n"),
            ]) { files in
                let html = try files.at(Self.page).text, js = try files.at(Self.script).text
                let all = files.map(\.text).joined(separator: "\n")
                let named = all.matches(of: #/https?:\/\/[^\s"'<>)]*/#).map { String($0.output) }
                let built = Set(Self.values(after: "createElement(", upTo: ")", in: js))
                var found = never.filter { all.lowercased().contains($0) }.map { "the page loads from elsewhere: \($0)" }
                found += inline.filter { html.lowercased().contains($0) }.map { "the page carries inline script or style: \($0)" }
                found += needed.filter { !html.contains($0) }.map { "the page lacks \($0)" }
                found += named.filter { !Self.addresses.contains($0) }.map { "the page names another address: \($0)" }
                if Self.count("<script", in: html.lowercased()) != 1 || Self.count("<link", in: html.lowercased()) != 1 {
                    found.append("the page loads another script or style than its own")
                }
                if built != builds { found.append("the page builds other elements: \(built.sorted())") }
                if named.isEmpty { found.append("the page does not name the store") }
                return found
            }
        }

        @Test("the page shows two pictures, the link's cover over https without a referrer and the store badge from its own folder")
        func thePageShowsOnlyTheCoverOfTheLink() throws {
            let neededInPage = ["<img class=\"cover\" id=\"cover\" alt=\"\" referrerpolicy=\"no-referrer\" hidden>",
                                "<img class=\"badge\" id=\"badge\" src=\"/l/app-store-badge-en.svg\""]
            let neededInScript = ["if (!usable(audio, [\"https://\"])) { continue; }",
                                  "if (!jamendo && link.a && link.a.indexOf(\"https://\") === 0)",
                                  "if (link.c && link.c.indexOf(\"https://\") === 0)", "cover.classList.add(\"failed\")"]
            let sources = ["\"/l/app-store-badge-de.svg\"", "link.a", "link.c", "row.audio"]
            try Fence.wholeSet(Self.parts() + Tree.shared.files(Self.badges), offenders: [
                try Self.planted(" referrerpolicy=\"no-referrer\"", "", in: Self.page),
                try Self.planted("<main>", "<main><img src=\"/l/count.png\">", in: Self.page),
                try Self.planted("if (link.c && link.c.indexOf(\"https://\") === 0)", "if (link.c)", in: Self.script),
                try Self.planted("if (!jamendo && link.a", "if (link.a", in: Self.script),
                try Tree.shared.file(Self.script).appending("\ncover.src = feed.image;\n"),
                try Self.planted("</svg>", "<script></script></svg>", in: Self.badges[1]),
            ]) { files in
                let html = try files.at(Self.page).text, js = try files.at(Self.script).text
                let css = try files.at(Self.style).text
                let set = Self.values(after: ".src = ", upTo: ";", in: js).sorted()
                let badges = try Self.badges.filter { path in
                    let svg = try files.at(path).text.lowercased()
                    return !svg.hasPrefix("<svg") || svg.contains("<script") || svg.contains("href") || svg.contains("<image")
                }
                var found = neededInPage.filter { !html.contains($0) }.map { "the page lacks \($0)" }
                found += neededInScript.filter { !js.contains($0) }.map { "the script lacks \($0)" }
                found += badges.map { "the badge runs or loads something: \($0)" }
                if Self.count("<img", in: html.lowercased()) != 2 { found.append("the page holds another picture than the cover and the badge") }
                if set != sources { found.append("the page loads from somewhere else: \(set)") }
                if !css.contains(".cover.failed { visibility: hidden; }") { found.append("a cover that does not load leaves a broken picture") }
                return found
            }
        }

        @Test("the head carries one card for every link, which says nothing of what is shared")
        func theHeadCarriesOneCardForEveryLink() throws {
            let needed = ["<meta property=\"og:title\" content=\"Mär\">", "<meta property=\"og:site_name\" content=\"Mär\">",
                          "<meta property=\"og:type\" content=\"website\">",
                          "<meta property=\"og:image\" content=\"https://maer.fm/l/maer-card.png\">",
                          "<meta property=\"og:image:width\" content=\"600\">", "<meta property=\"og:image:height\" content=\"600\">",
                          "<meta name=\"twitter:card\" content=\"summary\">"]
            try Fence.eachFile([Tree.shared.file(Self.page)], offenders: [
                try Self.planted("content=\"website\"", "content=\"music.song\"", in: Self.page),
                try Self.planted("<meta property=\"og:description\" content=\"", "<meta property=\"og:description\" content=\"{title}: ", in: Self.page),
                try Self.planted("<meta property=\"og:description\"", "<meta property=\"description\"", in: Self.page),
                try Self.planted("Opens in Mär", "Opens \u{2013} in Mär", in: Self.page),
            ]) { file in
                let head = file.text.components(separatedBy: "</head>")[0]
                let cards = head.components(separatedBy: "<meta").dropFirst().filter { $0.contains("og:") || $0.contains("twitter:") }
                let description = Self.values(after: "<meta property=\"og:description\" content=\"", upTo: "\"", in: head).first ?? ""
                var found = needed.filter { !head.contains($0) }.map { "the head lacks \($0)" }
                found += cards.filter { $0.contains("#") || $0.contains("{") }.map { "a card names something of the link: \($0)" }
                if description.isEmpty { found.append("the card has no description") }
                if description.contains("\u{2013}") || description.contains("\u{2014}") { found.append("a dash in the description") }
                return found
            }
        }

        @Test("the card's picture beside the page is a PNG of the size the head names")
        func theCardsPictureIsThere() throws {
            let data = try Data(contentsOf: Tree.shared.root.appendingPathComponent("site/l/maer-card.png"))
            /// Width and height from the head of a PNG; nil for anything else.
            func size(_ data: Data) -> [Int]? {
                let bytes = [UInt8](data.prefix(24))
                guard bytes.count == 24, bytes.prefix(8) == [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A] else { return nil }
                return [16, 20].map { start in bytes[start..<(start + 4)].reduce(0) { $0 << 8 | Int($1) } }
            }
            try Fence.eachFile([Tree.shared.file(Self.page)], offenders: [
                try Self.planted("og:image:width\" content=\"600", "og:image:width\" content=\"601", in: Self.page),
                try Self.planted("og:image:height", "og:image:tall", in: Self.page),
            ]) { file in
                let named = ["width", "height"].compactMap {
                    Self.values(after: "<meta property=\"og:image:\($0)\" content=\"", upTo: "\"", in: file.text).first.flatMap { Int($0) }
                }
                return named.count == 2 && size(data) == named ? [] : ["the picture is \(size(data) ?? []), the head says \(named)"]
            }
            #expect(size(Data("GIF89a, not a picture of this form".utf8)) == nil, "the reader takes anything for a PNG")
        }
    }
}
