// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// A sentence with a count has a form for one and a form for many in every
/// language of the catalog: the app said "1 books" and "1 channels". Read
/// from the built app's language folders, as the app reads them.
struct CountPluralTests {
    /// The sentence of `key` in `language` with the counts filled in.
    static func said(_ key: String, _ language: String, _ counts: Int...) -> String {
        let bundle = Bundle.main.path(forResource: language, ofType: "lproj").flatMap(Bundle.init(path:)) ?? .main
        let format = bundle.localizedString(forKey: key, value: nil, table: "Localizable")
        return String(format: format, locale: Locale(identifier: language), arguments: counts.map { $0 as CVarArg })
    }

    static let books = "%lld books"
    static let allPlayed = "All %lld episodes are played."
    static let refused = "The server has refused this feed %lld times in a row."
    static let paidRefused = "The server has refused this paid feed %lld times in a row."
    static let showsAndStates = "%lld shows, %lld episodes with a state"
    static let privateFeeds = "%lld private feeds not exported, because they contain personal access links or come from your own server. Their listening states stay out with them."
    static let channels = "Connected: %lld channels in the group."
    static let keys = [books, allPlayed, refused, paidRefused, showsAndStates, privateFeeds, channels]

    @Test("English: none, one and many")
    func english() {
        #expect(Self.said(Self.books, "en", 0) == "0 books")
        #expect(Self.said(Self.books, "en", 1) == "1 book")
        #expect(Self.said(Self.books, "en", 7) == "7 books")
        #expect(Self.said(Self.allPlayed, "en", 1) == "The one episode is played.")
        #expect(Self.said(Self.allPlayed, "en", 7) == "All 7 episodes are played.")
        #expect(Self.said(Self.refused, "en", 0) == "The server has refused this feed 0 times in a row.")
        #expect(Self.said(Self.refused, "en", 1) == "The server has refused this feed once.")
        #expect(Self.said(Self.refused, "en", 3) == "The server has refused this feed 3 times in a row.")
        #expect(Self.said(Self.paidRefused, "en", 1) == "The server has refused this paid feed once.")
        #expect(Self.said(Self.paidRefused, "en", 3) == "The server has refused this paid feed 3 times in a row.")
        #expect(Self.said(Self.showsAndStates, "en", 0, 0) == "0 shows, 0 episodes with a state")
        #expect(Self.said(Self.showsAndStates, "en", 1, 1) == "1 show, 1 episode with a state")
        #expect(Self.said(Self.showsAndStates, "en", 3, 1) == "3 shows, 1 episode with a state")
        #expect(Self.said(Self.privateFeeds, "en", 1) == "1 private feed not exported, because it contains a personal access link or comes from your own server. Its listening states stay out with it.")
        #expect(Self.said(Self.privateFeeds, "en", 2).hasPrefix("2 private feeds not exported, because they"))
        #expect(Self.said(Self.channels, "en", 0) == "Connected: 0 channels in the group.")
        #expect(Self.said(Self.channels, "en", 1) == "Connected: 1 channel in the group.")
        #expect(Self.said(Self.channels, "en", 4) == "Connected: 4 channels in the group.")
    }

    @Test("German: one and many")
    func german() {
        #expect(Self.said(Self.books, "de", 1) == "1 Buch")
        #expect(Self.said(Self.books, "de", 0) == "0 Bücher")
        #expect(Self.said(Self.allPlayed, "de", 1) == "Die eine Folge ist gehört.")
        #expect(Self.said(Self.refused, "de", 1) == "Der Server lehnt diesen Feed seit einem Versuch ab.")
        #expect(Self.said(Self.paidRefused, "de", 1) == "Der Server lehnt diesen Bezahl-Feed seit einem Versuch ab.")
        #expect(Self.said(Self.showsAndStates, "de", 1, 3) == "1 Sendung, 3 Folgen mit Stand")
        #expect(Self.said(Self.privateFeeds, "de", 1).hasPrefix("1 privater Feed nicht exportiert, weil er"))
        #expect(Self.said(Self.channels, "de", 1) == "Verbunden: 1 Kanal in der Gruppe.")
    }

    @Test("every language: the sentence for one is not the sentence for many with the number changed", arguments: ["en", "de", "es", "fr", "it"])
    func everyLanguage(language: String) {
        for key in Self.keys {
            let two = key.components(separatedBy: "%lld").count - 1 == 2
            let one = two ? Self.said(key, language, 1, 1) : Self.said(key, language, 1)
            let many = two ? Self.said(key, language, 3, 3) : Self.said(key, language, 3)
            #expect(!one.isEmpty && one != key, "\(language): no sentence for \(key)")
            #expect(one != many.replacingOccurrences(of: "3", with: "1"), "\(language): one form for one and many: \(one)")
        }
    }
}
#endif
