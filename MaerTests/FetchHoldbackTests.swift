// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// A failed lookup is not asked again at once, and never kept as an answer.
struct FetchHoldbackTests {
    /// A clock the witness moves by hand. Unchecked because one lock guards
    /// the moment.
    nonisolated final class Clock: @unchecked Sendable {
        private let lock = NSLock()
        private var value = Date(timeIntervalSince1970: 1_000_000)
        var now: Date { lock.withLock { value } }
        func advance(_ seconds: TimeInterval) { lock.withLock { value += seconds } }
    }

    /// Unchecked because one lock guards the count.
    nonisolated final class Count: @unchecked Sendable {
        private let lock = NSLock()
        private var value = 0
        func add() { lock.withLock { value += 1 } }
        var count: Int { lock.withLock { value } }
    }

    @Test("a failure holds back, a cancellation and a gone one do not")
    func whatStartsAHoldback() {
        #expect(FetchHoldback.starts(after: URLError(.timedOut)))
        #expect(FetchHoldback.starts(after: APIError.http(503, "")))
        #expect(FetchHoldback.starts(after: DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "x"))),
                "eine Antwort, die nicht decodiert, ist ein Fehlschlag")
        #expect(!FetchHoldback.starts(after: CancellationError()), "ein Abbruch ist kein Ereignis")
        #expect(!FetchHoldback.starts(after: URLError(.cancelled)))
        #expect(!FetchHoldback.starts(after: APIError.http(404, "")), "weg ist ein Befund, kein Fehlschlag")
    }

    @Test("ten minutes after the failure it may be asked again, not before")
    func tenMinutes() {
        let failed = Date(timeIntervalSince1970: 0)
        #expect(FetchHoldback.seconds == 600)
        #expect(FetchHoldback.mayAsk(failedAt: nil, now: failed))
        #expect(!FetchHoldback.mayAsk(failedAt: failed, now: failed.addingTimeInterval(599)))
        #expect(FetchHoldback.mayAsk(failedAt: failed, now: failed.addingTimeInterval(600)))
    }

    @Test("the flight asks again after a failure only after the holdback")
    func theFlightWaitsOutTheHoldback() async throws {
        let clock = Clock()
        let held = Count()
        let runs = Count()
        let flights = CoalescedFlights<Int>(capacity: FlightCapacity(entries: 8, bytes: 100), holdsBack: true,
                                            now: { clock.now }, onHeldBack: { _ in held.add() })
        await #expect(throws: URLError.self) {
            try await LookupOccasion.automatic {
                try await flights.value(for: "k") { runs.add(); throw URLError(.timedOut) }
            }
        }
        await #expect(throws: FetchHeldBack.self) {
            try await LookupOccasion.automatic {
                try await flights.value(for: "k") { runs.add(); return (1, 1) }
            }
        }
        #expect(runs.count == 1 && held.count == 1, "im Rueckhalt kein Netzabruf, eine Zaehlzeile")
        clock.advance(FetchHoldback.seconds)
        #expect(try await LookupOccasion.automatic {
            try await flights.value(for: "k") { runs.add(); return (2, 1) }
        } == 2)
        #expect(runs.count == 2, "nach dem Rueckhalt fragt die naechste Frage")
    }

    /// A tap on "try again", an opened detail, a playback start: deliberate,
    /// the default. It reaches the network inside the holdback, and when it
    /// succeeds the holdback of the id is gone.
    @Test("a deliberate question reaches the network inside the holdback and ends it with a success")
    func aDeliberateQuestionAlwaysAsks() async throws {
        let clock = Clock()
        let held = Count()
        let runs = Count()
        let flights = CoalescedFlights<Int>(capacity: .none, holdsBack: true,
                                            now: { clock.now }, onHeldBack: { _ in held.add() })
        _ = try? await LookupOccasion.automatic {
            try await flights.value(for: "k") { runs.add(); throw URLError(.timedOut) }
        }
        #expect(try await flights.value(for: "k") { runs.add(); return (1, 1) } == 1,
                "Wiederholen per Tipp fragt, auch im Rueckhalt")
        #expect(runs.count == 2 && held.count == 0)
        #expect(try await LookupOccasion.automatic {
            try await flights.value(for: "k") { runs.add(); return (2, 1) }
        } == 2, "nach dem bewussten Erfolg fragt auch die Zelle wieder")
        #expect(runs.count == 3)
    }

    @Test("a holdback reaches no sentence that a person reads")
    func aHoldbackIsNeverSaid() {
        #expect(FreeCatalog.failureReason(FetchHeldBack(), online: true) == nil)
        #expect(FreeCatalog.failureReason(URLError(.timedOut), online: true) != nil, "ein echter Fehlschlag bleibt benannt")
    }

    /// Only an automatic question waits out a holdback, so the question
    /// after the cancellation is automatic too: a deliberate one would ask
    /// the network even inside a holdback and prove nothing.
    @Test("a cancellation does not hold back, and without a holdback the flight asks again at once")
    func aCancellationDoesNotHoldBack() async throws {
        let clock = Clock()
        let held = Count()
        let holding = CoalescedFlights<Int>(capacity: .none, holdsBack: true,
                                            now: { clock.now }, onHeldBack: { _ in held.add() })
        _ = try? await LookupOccasion.automatic {
            try await holding.value(for: "k") { throw CancellationError() }
        }
        #expect(try await LookupOccasion.automatic {
            try await holding.value(for: "k") { (1, 1) }
        } == 1, "die automatische Frage nach einem Abbruch fragt sofort")
        #expect(held.count == 0)
        let plain = CoalescedFlights<Int>(capacity: .none, now: { clock.now })
        _ = try? await plain.value(for: "k") { throw URLError(.timedOut) }
        #expect(try await plain.value(for: "k") { (2, 1) } == 2, "ohne Rueckhalt wie in F1a")
    }

    @Test("forgetting clears the kept answer, the next question asks the network")
    func forgetDropsTheKeptAnswer() async throws {
        let runs = Count()
        let flights = CoalescedFlights<Int>(capacity: FlightCapacity(entries: 8, bytes: 100))
        _ = try await flights.value(for: "k") { runs.add(); return (1, 1) }
        _ = try await flights.value(for: "k") { runs.add(); return (1, 1) }
        #expect(runs.count == 1)
        await flights.forget("k")
        #expect(await flights.storedCount == 0)
        _ = try await flights.value(for: "k") { runs.add(); return (1, 1) }
        #expect(runs.count == 2)
    }

    /// The kept answer of a release may describe one that is gone. Where
    /// playback visibly failed the player forgets it, and the next question
    /// asks the network. That every place which says a failure does so is a
    /// fence over the tree.
    @MainActor
    @Test("a visibly failed playback forgets the catalog answer", .ownStores)
    func aFailedPlaybackForgetsTheAnswer() async throws {
        let identifier = "witness-\(UUID().uuidString)", other = "witness-\(UUID().uuidString)"
        let answer = try JSONDecoder().decode(ArchiveOrgClient.MetadataResponse.self, from: Data(#"{"files":[]}"#.utf8))
        for kept in [identifier, other] {
            _ = try await ArchiveOrgClient.metadataFlights.value(for: kept) { (answer, 1) }
            #expect(await ArchiveOrgClient.metadataFlights.kept(for: kept) != nil, "the precondition: the answer is kept")
        }
        let track = ABSAudioTrack(index: 0, startOffset: 0, duration: 600, contentUrl: "part.mp3", metadata: nil)
        let release = LibraryItemDetail(id: FreeCatalog.archivePrefix + identifier,
                                        media: LibraryItemMedia(metadata: nil, duration: 600, chapters: nil, tracks: [track]),
                                        userMediaProgress: nil)
        let player = PlayerViewModel(provider: UnreachableProvider(), localTracks: { _ in [:] }, isOnline: { true },
                                     stats: OwnStats.make())
        player.takesTheSession = {}
        await player.load(item: release)
        player.play()
        await eventually("the player says the failure") { player.sourceHint?.kind == .loadFailed }
        await eventually("the kept answer goes") { await ArchiveOrgClient.metadataFlights.kept(for: identifier) == nil }
        #expect(await ArchiveOrgClient.metadataFlights.kept(for: other) != nil, "the answer of another release went too")
        player.stop()
        await ArchiveOrgClient.forgetMetadata(identifier: other)
    }
}
#endif
