// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// A server's own headers in the sealed block of the feed credentials, in
/// the form the platforms agreed: `serverHeaders|<key>` with `h` and `t`.
struct FeedAuthHeadersBlockTests {
    static let base = URL(string: "https://music.example.test/sub")!
    static var key: String { ServerHeaderTravel.prefix + ServerHeaderRule.key(base)! }
    static func header(_ name: String, _ value: String) -> ServerHeaderRule.Header {
        ServerHeaderRule.Header(name: name, value: value)
    }
    static let gate = header("X-Gate", "tor-7")

    static func block(_ entries: [String: Any]) throws -> Data {
        try JSONSerialization.data(withJSONObject: ["v": 1, "e": entries], options: [.sortedKeys])
    }

    static func headers(_ data: Data) -> [String: ServerHeaderTravel.Entry]? {
        guard case .entries(let entries) = ServerHeaderTravel.decode(data) else { return nil }
        return entries
    }

    @Test("a block carries the headers of a server under its one key and reads them back")
    func aBlockCarriesTheHeaders() throws {
        let travel = [Self.key: ServerHeaderTravel.Entry(headers: [Self.gate], at: 1_000)]
        let data = try #require(FeedAuthBlock.encode([:], headers: travel))
        #expect(Self.headers(data) == travel, "the headers did not come back: \(String(describing: Self.headers(data)))")
        let text = String(decoding: data, as: UTF8.self)
        #expect(text.contains("\"\(Self.key.replacingOccurrences(of: "/", with: "\\/"))\"") || text.contains("\"\(Self.key)\""),
                "the entry stands under another key: \(text)")
    }

    @Test("only a literal empty list is a tombstone; a list the reader refuses whole falls out and removes nothing")
    func theTombstoneIsTheEmptyList() throws {
        let tomb = try Self.block([Self.key: ["h": [], "t": 2_000]])
        #expect(Self.headers(tomb) == [Self.key: ServerHeaderTravel.Entry(headers: [], at: 2_000)])
        let refused = try Self.block([Self.key: ["h": [["name": "Host", "value": "anderer.example"]], "t": 2_000]])
        #expect(Self.headers(refused)?.isEmpty == true, "a refused list read as a tombstone")
        let missing = try Self.block([Self.key: ["t": 2_000]])
        #expect(Self.headers(missing)?.isEmpty == true, "an entry without a list read as a tombstone")
    }

    @Test("a reserved name and a control character in a value fall on reading; the others stay")
    func aRefusedHeaderFallsOnReading() throws {
        let data = try Self.block([Self.key: ["h": [["name": "Authorization", "value": "Bearer x"],
                                                    ["name": "X-Gate", "value": "tor-7"],
                                                    ["name": "X-Line", "value": "a\nb"]], "t": 3_000]])
        #expect(Self.headers(data) == [Self.key: ServerHeaderTravel.Entry(headers: [Self.gate], at: 3_000)])
    }

    @Test("a key that is not the one key of its own address is skipped")
    func aKeyOfAnotherSpellingIsSkipped() throws {
        let odd = "HTTPS://MUSIC.EXAMPLE.TEST/sub/"
        let oddURL = try #require(URL(string: odd))
        try #require(ServerHeaderRule.key(oddURL) != odd)
        let data = try Self.block([ServerHeaderTravel.prefix + odd: ["h": [["name": "X-Gate", "value": "tor-7"]], "t": 3_000],
                                   Self.key: ["h": [["name": "X-Gate", "value": "tor-7"]], "t": 3_000]])
        #expect(Self.headers(data).map { Array($0.keys) } == [Self.key])
    }

    @Test("a block of a newer format or no block at all gives no headers")
    func aNewerOrBrokenBlockGivesNone() throws {
        let newer = try JSONSerialization.data(withJSONObject: ["v": 2, "e": [:]])
        #expect(ServerHeaderTravel.decode(newer) == .newerFormat(2))
        #expect(ServerHeaderTravel.decode(Data("kein block".utf8)) == .unreadable)
    }

    @Test("per server the newer moment wins, the own entry on an equal one; a newer tombstone removes, an older does not")
    func theNewerMomentWins() {
        typealias E = ServerHeaderTravel.Entry
        let other = Self.header("X-Gate", "tor-8")
        let own = ["a": E(headers: [Self.gate], at: 100), "b": E(headers: [Self.gate], at: 300),
                   "d": E(headers: [Self.gate], at: 400)]
        let theirs = [["a": E(headers: [other], at: 200), "b": E(headers: [other], at: 300),
                       "c": E(headers: [], at: 50), "d": E(headers: [], at: 350)]]
        let merged = ServerHeaderTravel.merged(own: own, theirs: theirs)
        #expect(merged["a"] == E(headers: [other], at: 200))
        #expect(merged["b"] == E(headers: [Self.gate], at: 300), "an equal moment took the other's")
        #expect(merged["c"] == E(headers: [], at: 50))
        #expect(merged["d"] == E(headers: [Self.gate], at: 400), "an older tombstone removed")
        let removed = ServerHeaderTravel.merged(own: own, theirs: [["a": E(headers: [], at: 900)]])
        #expect(removed["a"] == E(headers: [], at: 900), "a newer tombstone did not remove")
    }

    @Test("a block as the other platforms write it, with credentials and headers, reads both")
    func aBlockOfTheOtherPlatformsReads() throws {
        let plain = Data(#"{"e":{"feed-1":{"p":"pw-anna","t":5,"u":"anna"},"\#(Self.key)":{"h":[{"name":"X-Gate","value":"tor-7"}],"t":1700}},"v":1}"#.utf8)
        guard case .entries(let credentials) = FeedAuthBlock.decode(plain) else {
            Issue.record("the credentials did not read"); return
        }
        #expect(Array(credentials.keys) == ["feed-1"])
        #expect(Self.headers(plain) == [Self.key: ServerHeaderTravel.Entry(headers: [Self.gate], at: 1_700)])
    }

    // MARK: What stays as it is

    @Test("a block without headers reads as none, and today's reader of the credentials skips the header entries")
    func aBlockWithoutHeadersReadsAsBefore() throws {
        let old = try #require(FeedAuthBlock.encode(["feed-1": FeedKeySealingTests.entry("anna", at: 5)]))
        #expect(Self.headers(old)?.isEmpty == true)
        let mixed = try Self.block(["feed-1": ["u": "anna", "p": "pw", "t": 5],
                                    Self.key: ["h": [["name": "X-Gate", "value": "tor-7"]], "t": 1_700]])
        guard case .entries(let credentials) = FeedAuthBlock.decode(mixed) else {
            Issue.record("the credentials did not read"); return
        }
        #expect(Array(credentials.keys) == ["feed-1"], "the reader of the credentials took a header entry")
    }

    @Test("a block without headers is written byte for byte as before")
    func aBlockWithoutHeadersIsWrittenAsBefore() throws {
        let data = try #require(FeedAuthBlock.encode(["feed-1": FeedKeySealingTests.entry("anna", at: 5)]))
        #expect(String(decoding: data, as: UTF8.self) == #"{"e":{"feed-1":{"p":"geheim-anna","t":5,"u":"anna"}},"v":1}"#)
    }
}
#endif
