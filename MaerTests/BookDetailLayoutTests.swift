// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The book page's form by its window: two columns only where it is wide
/// and not a phone on its side; folded and on the iPhone it stays as it was.
struct BookDetailLayoutTests {
    @Test("the open Duo on its side and an iPad in landscape get two columns")
    func wideWindowsGetTwoColumns() {
        #expect(BookDetailLayout.of(width: 951, height: 678, compactHeight: false) == .twoColumns)
        #expect(BookDetailLayout.of(width: 1366, height: 1024, compactHeight: false) == .twoColumns)
    }

    @Test("a phone on its side, the folded Duo on its side and upright windows keep their form")
    func otherWindowsKeepTheirForm() {
        #expect(BookDetailLayout.of(width: 956, height: 440, compactHeight: true) == .sideBySide)
        #expect(BookDetailLayout.of(width: 678, height: 466, compactHeight: false) == .sideBySide)
        #expect(BookDetailLayout.of(width: 440, height: 956, compactHeight: false) == .hero)
        #expect(BookDetailLayout.of(width: 678, height: 951, compactHeight: false) == .hero)
        #expect(BookDetailLayout.of(width: 1024, height: 1366, compactHeight: false) == .hero)
        // The first layout pass can report no height: never the wide form then.
        #expect(BookDetailLayout.of(width: 951, height: 0, compactHeight: false) == .hero)
    }
}

/// One plain text from the HTML of a description, for books, shows and
/// episodes: the same answer every time, `&amp;` decoded last.
struct HTMLPlainTextTests {
    @Test("a description becomes the same text every time, an escaped character stays escaped")
    func theEntitiesDecodeInOneOrder() {
        #expect(htmlPlainText("&amp;lt;b&amp;gt;") == "&lt;b&gt;", "an escaped entity stays the text it names")
        #expect(htmlPlainText("<p>Kapitel&nbsp;1 &amp; 2</p><br/>&quot;Ja&quot;, sagt &apos;er&#39; &lt;leise&gt;")
                == "Kapitel 1 & 2\n\n\n\"Ja\", sagt 'er' <leise>")
        #expect(htmlEntities.last?.entity == "&amp;", "the ampersand goes last")
    }

    @Test("biography and album notes become the same plain text as a book description, empty is nothing")
    func musicNotesTakeThePlainText() {
        let note = "<p>Rock &amp; Roll</p>Peter&#39;s <a href=\"https://example.org\">Band</a>"
        #expect(htmlPlainTextOrNil(note) == htmlPlainText(note))
        #expect(htmlPlainTextOrNil(note) == "Rock & Roll\n\nPeter's Band")
        #expect(htmlPlainTextOrNil(nil) == nil)
        #expect(htmlPlainTextOrNil("") == nil)
        #expect(htmlPlainTextOrNil("<p> </p>") == nil, "only tags is no text")
    }
}
#endif
