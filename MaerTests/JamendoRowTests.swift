// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Testing
import Foundation
import Synchronization
@testable import Maer

/// The Jamendo row: a reported failure does not decay into an
/// empty answer, and the first good answer of the day carries the day.
struct JamendoRowTests {

    /// Jamendo reports errors INSIDE a 200: the envelope says `failed` and
    /// carries code and message. Read as `results ?? []`, a
    /// throttle could not be told apart from an empty chart, the line
    /// „hat ohne Titel geantwortet" stood for something that was never an empty
    /// answer. Checked against a literal of the REAL form.
    @Test("a reported failure THROWS instead of decaying into an empty list")
    func aStatedFailureThrowsInsteadOfDecaying() throws {
        // The red probe carries `results: []` TOO: exactly then the old
        // form silently returned an empty list.
        let fehlschlag = Data("""
        {"headers":{"status":"failed","code":5,"error_message":"Suspended or unknown client Id","warnings":"","results_count":0},"results":[]}
        """.utf8)
        #expect(throws: JamendoDecoder.JamendoFailure.self) {
            _ = try JamendoDecoder.decodeTracks(fehlschlag)
        }
        do {
            _ = try JamendoDecoder.decodeTracks(fehlschlag)
        } catch let failure as JamendoDecoder.JamendoFailure {
            #expect(failure.code == 5, "der gemessene Code reist nicht mit")
            #expect(failure.message?.contains("client Id") == true)
        }

        // A good answer still delivers its titles.
        let gut = Data("""
        {"headers":{"status":"success","code":0,"error_message":"","results_count":1},"results":[{"id":"168","name":"J'm'e FPM","artist_name":"TriFace","image":"","audio":"https://example.org/a.mp3","shareurl":"https://example.org","duration":183}]}
        """.utf8)
        let tracks = try JamendoDecoder.decodeTracks(gut)
        #expect(tracks.count == 1)
        #expect(tracks.first?.name == "J'm'e FPM")

        // And a REALLY empty good answer stays an empty list:
        // empty is a meaningful value, not an error.
        let leer = Data("""
        {"headers":{"status":"success","code":0,"error_message":"","results_count":0},"results":[]}
        """.utf8)
        #expect(try JamendoDecoder.decodeTracks(leer).isEmpty)
    }

    /// The Jamendo track in the day store: the source form survives the
    /// write path, and its rule differs from the other
    /// surfaces, so that a window or ordering change makes old answers
    /// unfindable.
    @Test("the Jamendo track survives the day and carries its own rule")
    func theJamendoLaneSurvivesItsDay() throws {
        let own = OwnDefaults()
        defer { own.remove() }
        let defaults = own.defaults
        let heute = Date(timeIntervalSince1970: 1_756_000_000)

        let id = CatalogShelfSource.stockId(surface: JamendoClient.daySurface,
                                            shelf: "popular")
        let track = JamendoTrack(id: "168", name: "T", artist_name: "A", image: nil,
                                 audio: "https://example.org/a.mp3", shareurl: nil,
                                 duration: 183)
        #expect(CatalogShelfSource.shelfStore.store(
            .found(CatalogShelfSource.ShelfStock(total: nil, books: nil, docs: nil,
                                                 tracks: [track])),
            for: id, rule: JamendoClient.popularRule, defaults: defaults, now: heute))

        // dayBound checks against NOW; the entry of `heute` is visible to the
        // test only through `load` with the same point in time.
        let geladen = CatalogShelfSource.shelfStore.load(
            defaults: defaults, now: heute, rule: CatalogShelfSource.shelfRule(forId:))
        #expect(geladen[id]??.tracks?.first?.id == "168",
                "die Quellform ueberlebt den Schreibweg nicht")

        // The rule is that of the Jamendo track, not empty and not that of a
        // different surface. An empty rule would keep every old entry
        // alive, no matter what changes.
        #expect(CatalogShelfSource.shelfRule(forId: id) == JamendoClient.popularRule)
        #expect(!JamendoClient.popularRule.isEmpty)
        #expect(CatalogShelfSource.shelfRule(forId: id)
                != CatalogShelfSource.shelfRule(
                    forId: CatalogShelfSource.stockId(surface: "librivox", shelf: "popular")))
    }

    /// What the row asked Jamendo for, and what it answers next.
    private nonisolated final class Asked: Sendable {
        let offsets = Mutex<[Int]>([])
        let answers: Mutex<[Result<[JamendoTrack], URLError>]>
        init(_ answers: [Result<[JamendoTrack], URLError>]) { self.answers = Mutex(answers) }
        func next(_ offset: Int) throws -> [JamendoTrack] {
            offsets.withLock { $0.append(offset) }
            return try answers.withLock { $0.isEmpty ? .success([]) : $0.removeFirst() }.get()
        }
    }

    private static func row(_ asked: Asked, day: UserDefaults) async -> FreeCatalogLoader.Rows {
        var clients = CatalogLoaderWitness.answering()
        clients.jamendo.popularTracks = { _, _, offset, _ in try asked.next(offset) }
        let jamendoAlone = CatalogGates(librivox: false, archiveBooks: false, gutenberg: false, jamendo: true,
                                        freeAudiobooksArea: false, freeClassical: false, netlabels: false, languages: [])
        return await FreeCatalogLoader.load(using: clients, gates: jamendoAlone, dayStore: day)
    }

    @Test("only a good answer is written down: an empty and a failed one ask again, a good one carries the day without another question")
    func onlyAGoodAnswerIsWrittenDown() async {
        let own = OwnDefaults()
        defer { own.remove() }
        let asked = Asked([.success([]), .failure(URLError(.badServerResponse)), .success([CatalogLoaderWitness.track()])])
        let empty = await Self.row(asked, day: own.defaults)
        #expect(empty.freeMusic.isEmpty && empty.freeMusicProblem == String(localized: "Jamendo answered without tracks right now."))
        let failed = await Self.row(asked, day: own.defaults)
        #expect(failed.freeMusic.isEmpty && failed.freeMusicProblem == String(localized: "The Jamendo row could not be loaded."))
        let good = await Self.row(asked, day: own.defaults)
        #expect(good.freeMusic.count == 1 && good.freeMusicProblem == nil)
        #expect(asked.offsets.withLock { $0.count } == 3, "an answer without a track was written down for the day")
        let again = await Self.row(asked, day: own.defaults)
        #expect(again.freeMusic.map(\.id) == good.freeMusic.map(\.id), "the day does not carry its first good answer")
        #expect(asked.offsets.withLock { $0.count } == 3, "the row asked the network before it read the day")
    }

    @Test("the full count Jamendo names is read; without it, nothing is read and all stays as today")
    func theFullCountIsRead() {
        let named = #"{"headers":{"status":"success","code":0,"results_count":12,"results_fullcount":900},"results":[]}"#
        #expect(JamendoDecoder.decodeFullCount(Data(named.utf8)) == 900, "the number Jamendo named was not read")
        let without = #"{"headers":{"status":"success","code":0,"results_count":12},"results":[]}"#
        #expect(JamendoDecoder.decodeFullCount(Data(without.utf8)) == nil)
    }

    @Test("the chosen window of Jamendo only shrinks to the number Jamendo named, never grows past it")
    func aChosenWindowOnlyShrinks() {
        #expect(CatalogRotation.capped(remembered: 900, chosen: 6_000) == 900, "a stock of 900 rotated over the window of 6000")
        #expect(CatalogRotation.capped(remembered: 500_000, chosen: 6_000) == 6_000)
        #expect(CatalogRotation.capped(remembered: nil, chosen: 6_000) == 6_000, "without a named number all stays as today")
    }

    @Test("the twelve tracks of a day begin inside the number Jamendo named; without one the days spread over the whole window")
    func theRowCapsItsWindow() {
        let days = (0..<60).map { Date(timeIntervalSince1970: 1_756_000_000 + Double($0) * 86_400) }
        // 480 tracks: the best tenth is 48, four rows of twelve.
        let capped = Set(days.map { FreeCatalogLoader.jamendoOffset(remembered: 480, day: $0) })
        #expect(capped == [0, 12, 24, 36], "a day begins past the best of what the query holds: \(capped.sorted())")
        let whole = Set(days.map { FreeCatalogLoader.jamendoOffset(remembered: nil, day: $0) })
        #expect(whole == Set(stride(from: 0, to: JamendoClient.rotationWindow / CatalogRotation.windowShare, by: 12)), "\(whole.sorted())")
    }
}
