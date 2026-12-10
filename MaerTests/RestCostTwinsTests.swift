// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import os
@testable import Maer

/// The rest of the networking layer: heavy work on the main thread, twin
/// code for one question, a round that walks the stored values three
/// times, a 503 asked nine times, and a deliberate question that rides in
/// an automatic flight.
@MainActor
struct RestCostTwinsTests {
    // MARK: 47: heavy work leaves the main thread

    @Test("point 47: the parse of the Gutenberg file, the upload body, the opening of the sign-in blocks and the decode of a loaded cover run off the main thread")
    func heavyWorkLeavesTheMainThread() async throws {
        for seam in ["parsedGutenberg", "writeUploadBody", "openedBodies", "thumbnailOffMain", "pictureOffMain"] {
            OffMainProbe.forget(seam)
        }
        _ = await CatalogStockFetch.parsedGutenberg("")
        let body = FileManager.default.temporaryDirectory.appendingPathComponent("probe-\(UUID().uuidString).body")
        defer { try? FileManager.default.removeItem(at: body) }
        try await APIClient.writeUploadBody(to: body, boundary: "b", fields: [("title", "t")], files: [])
        _ = await FeedAuthSync.openedBodies([:], except: "own", code: nil, feed: nil)
        _ = await ImageCache.thumbnailOffMain(Data(), maxPixelSize: 10)
        _ = await Artwork.pictureOffMain(Data())
        for seam in ["parsedGutenberg", "writeUploadBody", "openedBodies", "thumbnailOffMain", "pictureOffMain"] {
            #expect(!OffMainProbe.ranOnMain(seam), "\(seam) ran on the main thread")
        }
    }

    @Test("point 47: a file name stands masked in the header of its part")
    func aFileNameIsMasked() {
        #expect(APIClient.quotedFilename(#"a"b.mp3"#) == "a%22b.mp3", "the quote breaks the header")
        #expect(APIClient.quotedFilename("a\r\nb.mp3") == "a%0D%0Ab.mp3", "a line break breaks the header")
        #expect(APIClient.quotedFilename("Kapitel 1.mp3") == "Kapitel 1.mp3")
    }

    // MARK: 48: twins become one

    @Test("point 48: one codec of the carrier rows, read back as it was written")
    func oneRowCodec() throws {
        let payload = Data("payload".utf8)
        let row = CarrierRowCodec.row(t: 5, tombstone: true, payload: payload)
        let back = try #require(CarrierRowCodec.record(row, withTombstone: true))
        #expect(back.t == 5 && back.tombstone && back.payload == payload)
        let stats = CarrierRowCodec.row(t: 7, tombstone: nil, payload: payload)
        #expect(stats.count == 2, "the row without a tombstone has two fields")
        #expect(CarrierRowCodec.record(stats, withTombstone: false)?.payload == payload)
        #expect(CarrierRowCodec.record(["x"], withTombstone: true) == nil)
    }

    @Test("point 48: the twins are one: the codec in one place, one follow, the playlists and the choices on the family path", .needsTheSources)
    func theTwinsAreOne() throws {
        let sources = ProjectFileIntegrityTests.sourceTexts(in: ["Sources"])
        let codecs = sources.filter { $0.1.contains("Data(base64Encoded: row[") }.map(\.0).sorted()
        #expect(codecs == ["CarrierRowCodec.swift"], "a row codec beside the one: \(codecs)")
        let follows = sources.filter { $0.1.contains("CarrierWay.mustChange(") }.map(\.0).sorted()
        #expect(follows.count == 1, "the follow of the carriers stands more than once: \(follows)")
        let carriers = try FetchAnswerTests.squeezedSource("Sources/Networking/MaerSyncCarriers.swift")
        // The entry points `writePlaylists` and `writeChoices` stay, one line
        // each onto the shared path, like `writeClaim` for the families per
        // device; the twins are the paths behind them.
        let twins = ["func flushPlaylists(", "func sendPlaylists(", "func takePlaylists(",
                     "func flushChoices(", "func sendChoices(", "func takeChoices("]
            .filter { carriers.contains($0) }
        #expect(twins.isEmpty, "the playlists and the choices keep their own path: \(twins)")
    }

    // MARK: 49: one walk

    nonisolated final class CountingDefaults: UserDefaults {
        let walks = OSAllocatedUnfairLock(initialState: 0)
        override func dictionaryRepresentation() -> [String: Any] {
            walks.withLock { $0 += 1 }
            return super.dictionaryRepresentation()
        }
    }

    @Test("point 49: a round of the choices walks the stored values once")
    func aRoundWalksOnce() throws {
        let suite = "walks-\(UUID().uuidString)"
        let defaults = try #require(CountingDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var clock: Double = 1_000_000
        let sync = UserChoiceCloudSync(defaults: defaults, cloud: UserChoiceFakeCloud(), syncEnabled: { true },
                                       now: { clock += 1; return clock }, idFormSettled: { true })
        defaults.walks.withLock { $0 = 0 }
        sync.reconcile()
        let walks = defaults.walks.withLock { $0 }
        #expect(walks == 1, "a round walked the stored values \(walks) times")
    }

    // MARK: 50: no repeat on a repeat

    @Test("point 50: a 503 the door already asked three times is not asked again above it; a timeout neither")
    func noRepeatOnARepeat() async {
        var calls = 0
        _ = try? await withRetry(attempts: 3, backoff: [0, 0]) { () async throws -> Int in
            calls += 1
            throw APIError.http(503, "")
        }
        #expect(calls == 1, "the 503 was asked again above the door: \(calls) times, the door three times each")
        calls = 0
        _ = try? await withRetry(attempts: 3, backoff: [0, 0]) { () async throws -> Int in
            calls += 1
            throw URLError(.timedOut)
        }
        #expect(calls == 1, "the timeout was asked again above the door: \(calls) times, the door already asked it three times")
    }

    // MARK: 51: a deliberate question is not automatic

    @Test("point 51: a deliberate caller that meets an automatic flight gets a deliberate one")
    func aDeliberateCallerIsDeliberate() async throws {
        let flights = CoalescedFlights<Int>(capacity: .none)
        let seen = OSAllocatedUnfairLock<[Bool]>(initialState: [])
        let (release, opener) = AsyncStream<Void>.makeStream()
        let first = Task {
            try await LookupOccasion.automatic {
                try await flights.value(for: "k") {
                    seen.withLock { $0.append(LookupOccasion.isDeliberate) }
                    for await _ in release { break }
                    return (1, 1)
                }
            }
        }
        for _ in 0..<200 where seen.withLock({ $0.isEmpty }) { await Task.yield() }
        let second = Task {
            try await LookupOccasion.deliberate {
                try await flights.value(for: "k") {
                    seen.withLock { $0.append(LookupOccasion.isDeliberate) }
                    return (2, 1)
                }
            }
        }
        for _ in 0..<200 where seen.withLock({ $0.count < 2 }) { await Task.yield() }
        #expect(seen.withLock { $0.contains(true) }, "the deliberate caller rode in the automatic flight")
        opener.yield()
        opener.finish()
        _ = try? await first.value
        _ = try? await second.value
    }
}
#endif
