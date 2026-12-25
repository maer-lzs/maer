// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// How an episode is named in the documents that travel. The cases live in
/// `Fixtures/Shared/sync/episode-names.json`, read by Swift and Kotlin alike;
/// the ones of a later build that writes outward names are not asked here,
/// except the pure name.
struct EpisodeNamesTests {
    nonisolated static let all = SharedCases.cases("episode-names", area: "sync")
    nonisolated static func asked(_ ask: String) -> [SharedCase] { all.filter { $0.ask == ask } }

    /// Bytes, not text: Swift calls a composed and a decomposed sign equal.
    static func bytes(_ text: String?) -> [UInt8]? { text.map { Array($0.utf8) } }

    @Test("shared cases: episode-names carries 106 cases")
    func casesLoaded() { #expect(Self.all.count == 106) }

    @Test("shared cases: whether an episode's own part is an address with access", arguments: Self.asked("addressWithAccess"))
    func addressWithAccess(_ c: SharedCase) throws {
        #expect(PodcastFeedAddress.isAddressWithAccess(try #require(c["input"]?.string)) == c["expect"]?.bool, "\(c.slug)")
    }

    @Test("shared cases: the name an episode leaves under", arguments: Self.asked("outward"))
    func outward(_ c: SharedCase) throws {
        let input = try c.value("input")
        let name = OutwardEpisodeName.of(try #require(input["id"]?.string), held: Set(input["held"]?.strings ?? []))
        #expect(Self.bytes(name) == Self.bytes(c["expect"]?.string), "\(c.slug)")
    }

    @Test("shared cases: the id a name belongs to on this device", arguments: Self.asked("inward"))
    func inward(_ c: SharedCase) throws {
        let input = try c.value("input")
        let name = try #require(input["name"]?.string)
        let names = EpisodeNames(document: [name], known: { input["known"]?.strings ?? [] })
        let own = names.isUnknown(name) ? nil : names.own(name)
        #expect(Self.bytes(own) == Self.bytes(c["expect"]?.string), "\(c.slug)")
    }

    @Test("shared cases: a shortcut's id means this episode, also the hashed one an earlier build gave out", arguments: Self.asked("siriNames"))
    func siriNames(_ c: SharedCase) throws {
        let input = try c.value("input")
        let id = try #require(input["id"]?.string), guid = try #require(input["guid"]?.string)
        #expect(OutwardEpisodeId.names(id, guid: guid) == c["expect"]?.bool, "\(c.slug)")
    }

    @Test("a guid in the form of a mail address leaves toward Siri as it is: it is no access")
    func aMailFormLeavesOpenTowardSiri() {
        #expect(OutwardEpisodeId.of("rss:k1:folge12@podcast.example") == "rss:k1:folge12@podcast.example")
        #expect(OutwardEpisodeId.of("rss:k1:https://name:wort@audio.probe.example/folge4.mp3").hasPrefix("rss:k1:h:"))
    }

    @Test("a document without an outward name asks for no episode")
    func withoutANameNothingIsAsked() {
        var asked = 0
        let names = EpisodeNames(document: ["rss:a:b", "sub:song:7"], device: ["rss:a:c"], known: { asked += 1; return [] })
        #expect(asked == 0)
        #expect(names.written("rss:a:b") == "rss:a:b" && names.own("rss:a:b") == "rss:a:b" && !names.isUnknown("rss:a:b"))
    }
}
#endif
