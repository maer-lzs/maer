// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// Of an address the person reads the host, the path and the names of its
/// parameters, never a value: no list knows every name access has.
struct ShownAddressTests {
    @Test("no value of a query is shown, whatever its name, and none behind a #", arguments: [
        ("https://feeds.example/a.xml?access_code=GEHEIM", "https://feeds.example/a.xml?access_code=••••"),
        ("https://feeds.example/a.xml?show=5&u=GEHEIM", "https://feeds.example/a.xml?show=••••&u=••••"),
        ("https://feeds.example/a.xml?token=GEHEIM", "https://feeds.example/a.xml?token=••••"),
        ("https://feeds.example/a.xml?api_key=GEHEIM&page=2", "https://feeds.example/a.xml?api_key=••••&page=••••"),
        ("feeds.example/a?id=GEHEIM", "feeds.example/a?id=••••"),
        ("https://feeds.example/a.xml#verify=GEHEIM", "https://feeds.example/a.xml"),
        ("https://feeds.example/a.xml?next=https://b.example/?t=GEHEIM", "https://feeds.example/a.xml?next=••••"),
    ])
    func noValueIsShown(raw: String, shown: String) {
        #expect(PodcastIdentity.shownFeedAddress(raw) == shown)
    }

    @Test("a name that can be a value itself is not shown", arguments: [
        ("https://feeds.example/a.xml?GEHEIM", "https://feeds.example/a.xml?…"),
        ("https://feeds.example/a.xml?page=2&GEHEIM", "https://feeds.example/a.xml?page=••••&…"),
        ("https://feeds.example/a.xml?a8f3c2=1", "https://feeds.example/a.xml?…"),
        ("https://feeds.example/a.xml?thisNameIsTooLongToBeOne=1", "https://feeds.example/a.xml?…"),
        ("https://feeds.example/a.xml?%47EHEIM=1", "https://feeds.example/a.xml?…"),
        // The signs a Base64 value ends with are no value of a name.
        ("https://feeds.example/a.xml?QWxhZGRpbjo=", "https://feeds.example/a.xml?…"),
        ("https://feeds.example/a.xml?QWxhZGRpbg==", "https://feeds.example/a.xml?…"),
    ])
    func aDoubtfulNameIsNotShown(raw: String, shown: String) {
        #expect(PodcastIdentity.shownFeedAddress(raw) == shown)
    }

    @Test("access in the path or before the host still leaves the host alone", arguments: [
        ("https://feeds.example/private/GEHEIM.rss?show=5", "https://feeds.example/…"),
        ("https://example.supercast.com/feeds/GEHEIM", "https://example.supercast.com/…"),
        ("https://anna:GEHEIM@feeds.example/a.xml", "https://feeds.example/…"),
        ("anna:GEHEIM@feeds.example/a.xml", "…"),
    ])
    func accessElsewhereIsHidden(raw: String, shown: String) {
        #expect(PodcastIdentity.shownFeedAddress(raw) == shown)
    }

    @Test("an address without parameters stays as it is, and a shown one is shown the same again")
    func aShownAddressStays() {
        #expect(PodcastIdentity.shownFeedAddress("https://feeds.example/open.xml") == "https://feeds.example/open.xml")
        for raw in ["https://feeds.example/a.xml?show=5&GEHEIM", "https://feeds.example/private/GEHEIM.rss", "https://feeds.example/a.xml?token=x"] {
            let shown = PodcastIdentity.shownFeedAddress(raw)
            // The history writes a stored line anew as long as it changes.
            #expect(PodcastIdentity.shownFeedAddress(shown) == shown, "\(shown)")
        }
    }
}
#endif
