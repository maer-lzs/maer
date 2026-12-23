// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The page `/l/` on maer.fm for a link without the app: it reads only the
/// fragment, asks no server of its own, reads the feed of a show or an
/// episode from the link's address in the visitor's browser, loads only its
/// own script, style and badge and the cover and audio of the link and of
/// its feed's episodes, sets no cookie, and runs no inline script or style,
/// so the site's policy (`script-src 'self'`, `style-src 'self'`) lets it
/// run. The form it reads is the one `SharedLink` writes.
struct SharedLinkPageTests {
    static let page = "site/l/index.html"
    static let script = "site/l/l.js"
    static let style = "site/l/l.css"
    /// The one address the page names: the app in the App Store.
    static let store = "https://apps.apple.com/app/id6799687154"
    /// The pages of a shared music track at its source, the id appended.
    static let jamendoTrack = "https://www.jamendo.com/track/"
    static let archiveDetails = "https://archive.org/details/"
    /// The picture of the preview card, the same for every link.
    static let card = "https://maer.fm/l/maer-card.png"

    private static func text(_ name: String) throws -> String {
        try String(contentsOf: SourceTree.root.appendingPathComponent(name), encoding: .utf8)
    }

    private static func count(_ needle: String, in text: String) -> Int {
        text.components(separatedBy: needle).count - 1
    }

    @Test("Fence: a music title names its provider and its page there, Jamendo never plays, archive.org carries the app's sentence", .needsTheSite)
    func aMusicTrackNamesItsSource() throws {
        let html = try Self.text(Self.page)
        let js = try Self.text(Self.script)
        // The two forms the app shares, and nothing else reads as a track.
        #expect(js.contains("var JAMENDO = /^jam:([0-9]+)$/;") && js.contains("var ARCHIVE = /^lva:([^#]+)#[0-9]+$/;"),
                "the page reads other track forms than SharedLink")
        #expect(js.contains("if (values.k === \"m\" && !JAMENDO.test(values.i) && !ARCHIVE.test(values.i)) { return null; }"))
        // The pages named: a track's page at its source, built from the id
        // of the link; the show's website from the feed, checked like every
        // address; an episode's page and its show's page, links of this page.
        let links = js.components(separatedBy: ".href = ").dropFirst().map { String($0.prefix(while: { $0 != ";" })) }
        #expect(links.sorted() == ["\"\(Self.archiveDetails)\" + encodeURIComponent(archive[1])",
                                   "\"\(Self.jamendoTrack)\" + jamendo[1]", "page", "row.page", "toShow", "website"],
                "the page links elsewhere: \(links)")
        #expect(js.contains("usable(feed.website, [\"https://\", \"http://\"]) ? feed.website : null"),
                "the website of a show is linked without the check")
        #expect(js.contains("return fragment.length > 4096 ? null : \"#\" + fragment;"),
                "a link of this page leaves the page")
        #expect(html.contains("<a class=\"source\" id=\"source\" rel=\"noreferrer noopener\" hidden></a>"))
        // The attribution and the rights sentence are the app's own.
        #expect(js.contains("viaJamendo: \"Creative Commons, via Jamendo\""), "the provider line is not the app's")
        #expect(js.contains(FreeCatalog.archiveRightsNotice), "the rights sentence is not the app's: \(FreeCatalog.archiveRightsNotice)")
    }

    @Test("the page reads the form that SharedLink writes: version, kinds, keys", .needsTheSite)
    func thePageReadsTheFormOfTheLink() throws {
        let js = try Self.text(Self.script)
        #expect(js.contains("indexOf(\"\(SharedLink.version)?\")"), "the page reads another version")
        for kind in ["e: [\"f\", \"g\"]", "s: [\"f\"]", "r: [\"i\"]", "b: [\"i\"]", "m: [\"i\"]"] {
            #expect(js.contains(kind), "the page misses the identity of a kind: \(kind)")
        }
        #expect(js.contains("> \(SharedLink.longestFragment)"), "the page reads a longer fragment than the app")
        for key in ["link.t", "link.s", "link.a", "link.c"] {
            #expect(js.contains(key), "the page does not show \(key)")
        }
        // The kinds and keys the app writes are the ones the page reads, and
        // the page stands at the path the app writes.
        let written = try #require(SharedLink.url(for: .episode(feedURL: "https://f.example/x", guid: "g",
                                                               .init(title: "T", subtitle: "S", audioURL: "https://a.example/a.mp3",
                                                                     coverURL: "https://c.example/c.jpg"))))
        let keys = written.fragment(percentEncoded: true)?.dropFirst(2).split(separator: "&")
            .map { String($0.split(separator: "=")[0]) } ?? []
        #expect(keys == ["k", "f", "g", "t", "s", "a", "c"], "the app writes other keys than the page reads: \(keys)")
        #expect("site" + written.path(percentEncoded: true) + "index.html" == Self.page, "the page stands elsewhere: \(written)")
    }
}
#endif
