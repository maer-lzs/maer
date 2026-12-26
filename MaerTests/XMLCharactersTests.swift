// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

struct XMLCharactersTests {
    @Test("a character named by its number or its name is read, each once, and an unknown one stays", arguments: [
        ("Society &amp; Culture", "Society & Culture"), ("TV &#38; Film", "TV & Film"), ("&#x26;&#X26;", "&&"),
        ("&amp;lt;", "&lt;"), ("&lt;&gt;&quot;&apos;", "<>\"'"), ("&nbsp; &#0; &#xD800; & ;", "&nbsp; &#0; &#xD800; & ;"),
    ])
    func eachIsReadOnce(written: String, read: String) {
        #expect(XMLCharacters.decoded(written) == read)
    }

    @Test("a feed picture and a topic named with numbers are read")
    func theReadersAsk() {
        #expect(FeedArtworkLookup.channelImageURL(fromHead: #"<channel><itunes:image href="https://img.example/a.jpg?w=1&#38;h=2"/>"#)?.absoluteString
                == "https://img.example/a.jpg?w=1&h=2")
        #expect(SmartFolderSuggestion.decoded("TV &#38; Film") == "TV & Film")
    }
}
#endif
