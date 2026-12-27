// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// The page of the podcast sources: one add at a time, the consent of an
/// origin while another feed needs it, and a picker that failed.
@MainActor
struct PodcastSourcePageTests {
    @Test("while a feed is being added a second tap adds nothing")
    func oneAddAtATime() {
        #expect(!PodcastSourceView.takesAdd(typed: "https://a.example/f", adding: true),
                "a second tap takes the login just written for the one that stood before")
        #expect(PodcastSourceView.takesAdd(typed: "https://a.example/f", adding: false))
        #expect(!PodcastSourceView.takesAdd(typed: "", adding: false))
    }

    @Test("a removed login leaves the consent of its origin while another feed there has a login")
    func theConsentStaysWhileItIsNeeded() {
        let gone = "http://feeds.example.org:8080/a.xml"
        let other = "http://feeds.example.org:8080/b.xml"
        let elsewhere = "http://feeds.example.org:9090/c.xml"
        func stays(_ feeds: [String], held: Bool?) -> Bool {
            PremiumFeedEditor.originStaysInUse(gone, feeds: feeds, held: { _ in held })
        }
        #expect(stays([gone, other], held: true), "the other feed loses the consent its login needs")
        #expect(stays([gone, other], held: nil), "a login that cannot be read now counts as none")
        #expect(!stays([gone, other], held: false))
        #expect(!stays([gone], held: true), "the feed itself keeps the consent of the login it lost")
        #expect(!stays([gone, elsewhere], held: true), "another port is another origin")
    }

    @Test("a file picker that failed is said, one that was closed is not")
    func aFailedPickerIsSaid() async {
        let failed = await ForeignImportReading.read(.failure(CocoaError(.fileReadNoPermission)), source: .opml)
        #expect(failed.pending == nil)
        #expect(failed.message?.contains("257") == true, "the page says nothing: \(failed.message ?? "nil")")
        let closed = await ForeignImportReading.read(.failure(CocoaError(.userCancelled)), source: .opml)
        #expect(closed.pending == nil && closed.message == nil)
    }
}

/// The characters a feed names by number or by name.
struct HTMLCharacterTests {
    @Test("a character named by number or by name is decoded", arguments: [
        ("it&#8217;s", "it\u{2019}s"), ("it&#x27;s", "it's"), ("it&#X2019;s", "it\u{2019}s"),
        ("a&rsquo;b", "a\u{2019}b"), ("a&mdash;b", "a\u{2014}b"), ("a&hellip;", "a\u{2026}"),
        ("&bdquo;Ja&ldquo;", "\u{201E}Ja\u{201C}"), ("&Uuml;ber &uuml;ber", "Über über"),
        ("it&#146;s", "it\u{2019}s"), ("&#128512;", "\u{1F600}"),
    ])
    @MainActor
    func namedCharacters(_ html: String, _ text: String) {
        #expect(htmlPlainText(html) == text)
    }

    @Test("what names no character stays as written, and an escaped name is decoded once", arguments: [
        ("AT&T; R&D", "AT&T; R&D"), ("&#0;x", "&#0;x"), ("&#129;x", "&#129;x"), ("&#xD800;x", "&#xD800;x"), ("&#99999999;", "&#99999999;"),
        ("&nosuchname;", "&nosuchname;"), ("&amp;#8217;", "&#8217;"), ("&amp;rsquo;", "&rsquo;"),
    ])
    @MainActor
    func theRestStays(_ html: String, _ text: String) {
        #expect(htmlPlainText(html) == text)
    }
}
#endif
