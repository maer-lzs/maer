// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// Flaws found in 3.8: the offline search names each kind of a music
/// server, the gain gives way where the bands already lift the sound, and
/// an open with a jump lands where it was asked.
@MainActor
struct FlawsFromThreeEightTests {
    // MARK: The offline search of the music servers

    @Test("offline every kind of a music server is named as it is: song, playlist, album, artist, book; an unknown kind falls out")
    func theOfflineSearchNamesEachKind() {
        let table: [(String, SearchResult.Kind?)] = [
            ("sub:song:1", .song), ("sub:playlist:2", .playlist), ("sub:album:3", .album), ("sub:artist:4", .artist),
            ("jf:song:5", .song), ("jf:playlist:6", .playlist), ("jf:album:7", .album), ("jf:artist:8", .artist),
            ("jf:book:9", .book), ("sub:genre:10", nil), ("jf:books:11", nil), ("sub:", nil), ("lva:x", nil),
        ]
        for (id, kind) in table {
            #expect(SearchResult.offlineKind(of: id) == kind, "\(id)")
        }
    }

    /// What a music source has met in this run, one of each kind, all with
    /// the searched word in their name.
    private static func stock(_ prefix: String) -> [String: LibraryItem] {
        let ids = ["song:1", "playlist:2", "album:3", "artist:4", "book:5", "genre:6"].map { "\(prefix):\($0)" }
        return Dictionary(uniqueKeysWithValues: ids.map { id in
            (id, LibraryItem(id: id, media: LibraryItemMedia(
                metadata: LibraryItemMetadata(title: "Nachtlied", authorName: nil, narratorName: nil, seriesName: nil,
                                              genres: nil, publishedYear: nil, description: nil),
                duration: nil, chapters: nil, tracks: nil), addedAt: nil))
        })
    }

    @Test("without the network both music servers find each kind under its own name and drop the kind no result names")
    func bothOfflineSearchesNameEachKind() async throws {
        let subsonic = SubsonicProvider(client: try #require(SubsonicClient(serverURL: "https://music.example.test",
                                                                            username: "hoerer", password: "geheim-42")))
        subsonic.itemsById = Self.stock("sub")
        let jellyfin = JellyfinProvider(client: JellyfinClient(serverURL: "https://jf.example.test", username: "hoerer", password: nil,
                                                               deviceId: "device-offline", accessToken: "token-1", userId: "u"))
        jellyfin.itemsById = Self.stock("jf")
        let kinds: [String: SearchResult.Kind] = ["song:1": .song, "playlist:2": .playlist, "album:3": .album, "artist:4": .artist,
                                                  "book:5": .book]
        for (prefix, source) in [("sub", subsonic as any SearchableProvider), ("jf", jellyfin as any SearchableProvider)] {
            let found = try await Reachability.$assumed.withValue(false) { try await source.search(query: "nachtlied") }
            #expect(Dictionary(uniqueKeysWithValues: found.map { ($0.id, $0.kind) })
                    == Dictionary(uniqueKeysWithValues: kinds.map { ("\(prefix):\($0.key)", $0.value) }), "\(prefix)")
        }
    }

    // MARK: The gain and the bands

    @Test("the lift of the bands and the gain stay under the ceiling together, for every preset, strength and gain")
    func theLiftHasACeiling() {
        for preset in SoundPresets.all {
            for strength in SoundSetting.strengths {
                for gain in [1.0, 1.5, 2.0] {
                    let setting = SoundSetting(presetID: preset.id, gain: gain, strength: strength)
                    let bands = max(0, setting.shapedPreset.bandGainsDB.max() ?? 0)
                    let lift = bands + 20 * log10(setting.playedGain)
                    #expect(lift <= SoundSetting.boostCeilingDB + 0.001, "\(preset.id) \(strength) \(gain): \(lift) dB")
                    #expect(setting.playedGain >= 1 && setting.playedGain <= setting.clampedGain)
                }
            }
        }
        // The measured case: spoken word at 4 with 200 % lifted the voice by about 16 dB.
        let spoken = SoundSetting(presetID: "speech", gain: 2, strength: 4)
        #expect(abs(spoken.playedGain - 1) < 0.001, "spoken word at 4 leaves no room for gain")
        // Without bands the gain stays whole.
        #expect(SoundSetting(presetID: "off", gain: 2).playedGain == 2)
    }

    @Test("the filter plays and the curve draws the gain that is left beside the bands, not the one that was set")
    func theFilterUsesThePlayedGain() {
        for setting in [SoundSetting(presetID: "speech", gain: 2, strength: 4), SoundSetting(presetID: "off", gain: 2),
                        SoundSetting(presetID: "speech", gain: 2, strength: 1)] {
            let name = "\(setting.presetID) \(setting.strength)"
            #expect(SoundChain(setting: setting, sampleRate: 44_100, channels: 1).gain == Float(setting.playedGain), "\(name)")
            let bandsAlone = SoundSetting(presetID: setting.presetID, gain: 1, strength: setting.strength)
            let lift = SoundCurve.decibels(setting, at: 1000) - SoundCurve.decibels(bandsAlone, at: 1000)
            #expect(abs(lift - 20 * log10(setting.playedGain)) < 0.001, "\(name): the curve lifts by \(lift) dB")
        }
        #expect(SoundChain(setting: SoundSetting(presetID: "speech", gain: 2, strength: 4), sampleRate: 44_100, channels: 1).gain == 1,
                "spoken word at 4 is lifted past the ceiling")
    }

    // MARK: An open with a jump lands

    /// A source with one silent local track of 60 s.
    @MainActor
    final class OneTrackProvider: AudioProvider {
        let file: URL
        init(file: URL) { self.file = file }
        var providerId: String { "one-track" }
        var keepsMarksOnDevice: Bool { true }
        var capabilities: ProviderCapabilities { [] }
        var streamAuthHeaders: [String: String] { [:] }
        var isAvailable: Bool { true }
        var accessUnknown: Bool { false }
        func fetchLibraries() async throws -> [ABSLibrary] { [] }
        func fetchLibraryItems(libraryId: String) async throws -> [LibraryItem] { [] }
        func fetchItemDetail(itemId: String) async throws -> LibraryItemDetail {
            let track = ABSAudioTrack(index: 0, startOffset: 0, duration: 60, contentUrl: "one.wav", metadata: nil)
            let media = LibraryItemMedia(metadata: LibraryItemMetadata(title: "One", authorName: nil, narratorName: nil,
                                                                       seriesName: nil, genres: nil, publishedYear: nil,
                                                                       description: nil),
                                         duration: 60, chapters: nil, tracks: [track])
            return LibraryItemDetail(id: itemId, media: media, userMediaProgress: nil)
        }
        func coverURL(forItemId itemId: String) -> URL? { nil }
        func streamURL(forContentPath contentPath: String) -> URL? { file }
        func fetchAllProgress() async throws -> [String: BookProgress] { [:] }
        func updateProgress(itemId: String, currentTime: Double, duration: Double, isFinished: Bool) async throws {}
        func fetchBookmarks(itemId: String) async throws -> [ABSBookmark] { [] }
        func createBookmark(itemId: String, time: Double, title: String) async throws {}
        func deleteBookmark(itemId: String, time: Double) async throws {}
    }

    @Test("an open with a jump stands and the jump lands: a chapter of a title that does not run starts where it was asked")
    func theOpenStandsAndTheJumpLands() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("one-track-\(UUID().uuidString).wav")
        try SilentAudio.wav(seconds: 60).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let source = OneTrackProvider(file: file)
        let coordinator = CoordinatorRig.make(provider: source)
        coordinator.route = { _ in source }
        let id = "open-lands-\(UUID().uuidString)"
        let title = LibraryItem(id: id, media: LibraryItemMedia(metadata: nil, duration: 60, chapters: nil, tracks: nil), addedAt: nil)
        await Reachability.$assumed.withValue(true) {
            await coordinator.open(item: title, thenSeekTo: 42)
        }
        defer { coordinator.viewModel?.stop() }
        #expect(coordinator.activeItem?.id == id, "the open does not stand")
        #expect(coordinator.viewModel?.item?.id == id)
        #expect(abs((coordinator.viewModel?.currentTime ?? -1) - 42) < 0.5,
                "the jump did not land: \(coordinator.viewModel?.currentTime ?? -1)")
    }
}
#endif
