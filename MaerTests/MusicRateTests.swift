// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import AVFoundation
@testable import Maer

/// Music plays at 1.0: the player shows no speed for music, so the speed of
/// books never reaches a song. The remembered speed of a title is never
/// deleted and counts again when the title loads as a book.
@MainActor
@Suite(.serialized)
struct MusicRateTests {
    // MARK: - The rule

    @Test("music loads at 1.0 over a remembered speed")
    func musicLoadsAtOneOverARememberedSpeed() {
        #expect(PlaybackRateRule.atLoad(isMusic: true, remembered: 1.25, showRate: nil, fallback: 1.5) == 1.0)
    }

    @Test("music loads at 1.0 over the default speed")
    func musicLoadsAtOneOverTheDefault() {
        #expect(PlaybackRateRule.atLoad(isMusic: true, remembered: nil, showRate: nil, fallback: 1.5) == 1.0)
    }

    // MARK: - The load, on the simulator

    /// Loads a title of this id from a server that answers a tone, starts it
    /// and gives back the model's speed, the player's speed and the
    /// remembered speed after the load.
    private func loaded(_ id: String, remembered: Float?) async throws -> (model: Float, player: Float, stored: Float?) {
        let file = try TickWorkTests().tone(seconds: 60)
        defer { try? FileManager.default.removeItem(at: file) }
        let key = AppStorageKeys.playbackRate(id)
        defer { UserDefaults.standard.removeObject(forKey: key) }
        if let remembered { UserDefaults.standard.set(remembered, forKey: key) }
        let server = ResumeStandTests.SharedServer(file: file.path, position: 0)
        let model = PlayerViewModel(provider: server, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        await model.load(item: try await server.fetchItemDetail(itemId: id))
        model.play(caller: "witness")
        let result = (model.playbackRate, model.player?.rate ?? -1, AppStorageKeys.float(key))
        model.stop()
        return result
    }

    @Test("a song of Jamendo, Musopen and a music server loads and plays at 1.0, and its remembered speed stays", .needsAudio)
    func aSongPlaysAtOne() async throws {
        let tag = UUID().uuidString.prefix(8)
        for id in ["jam:rate-\(tag)", "mso:rate-\(tag)", "sub:song:rate-\(tag)"] {
            let (model, player, stored) = try await loaded(id, remembered: 1.25)
            #expect(model == 1.0, "\(id) loads at \(model)")
            #expect(player == 1.0, "\(id) plays at \(player)")
            #expect(stored == 1.25, "\(id) lost its remembered speed: \(String(describing: stored))")
        }
    }

    @Test("Fence: the load sets the speed only through the rule", .needsTheSources)
    func theLoadAsksTheRule() throws {
        let model = try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/ViewModels/PlayerViewModel.swift"))
        #expect(model.contains("playbackRate = PlaybackRateRule.atLoad("), "the load does not ask the rule")
        #expect(!model.contains("GutenbergMusic.loadRate("), "the narrow speed of Gutenberg music still stands beside the rule")
    }

    // MARK: - What must keep working

    @Test("a book with a remembered 1.25 loads and plays at 1.25", .needsAudio)
    func aBookKeepsItsSpeed() async throws {
        let (model, player, stored) = try await loaded("book-rate-\(UUID().uuidString.prefix(8))", remembered: 1.25)
        #expect(model == 1.25)
        #expect(player == 1.25)
        #expect(stored == 1.25)
    }

    @Test("a book without a remembered speed takes the default")
    func aBookTakesTheDefault() {
        #expect(PlaybackRateRule.atLoad(isMusic: false, remembered: nil, showRate: nil, fallback: 1.5) == 1.5)
    }

    @Test("an episode takes the speed of its show, without one the default")
    func anEpisodeTakesItsShow() {
        #expect(PlaybackRateRule.atLoad(isMusic: false, remembered: nil, showRate: 1.3, fallback: 1.5) == 1.3)
        #expect(PlaybackRateRule.atLoad(isMusic: false, remembered: 1.1, showRate: 1.3, fallback: 1.5) == 1.1)
    }

    @Test("radio is no music by form and keeps today's order")
    func radioKeepsTodaysOrder() {
        let station = ItemNamespace.radioBrowserPrefix + "rate"
        let music = MediaFamily.isMusicByForm(station)
        #expect(!music)
        #expect(PlaybackRateRule.atLoad(isMusic: music, remembered: nil, showRate: nil, fallback: 1.5) == 1.5)
    }

    @Test("Gutenberg: a music work loads at 1.0, a book at its speed")
    func gutenbergFollowsItsForm() {
        let music = MediaFamily.isMusicByForm("gut:9001", markedForm: .album)
        let book = MediaFamily.isMusicByForm("gut:9002", markedForm: nil)
        #expect(PlaybackRateRule.atLoad(isMusic: music, remembered: 1.25, showRate: nil, fallback: 1.5) == 1.0)
        #expect(PlaybackRateRule.atLoad(isMusic: book, remembered: 1.25, showRate: nil, fallback: 1.5) == 1.25)
    }

    @Test("archive.org: an album loads at 1.0, a work at its speed")
    func archiveFollowsItsForm() {
        let album = MediaFamily.isMusicByForm("lva:alb", markedForm: .album)
        let work = MediaFamily.isMusicByForm("lva:wrk", markedForm: .work)
        #expect(PlaybackRateRule.atLoad(isMusic: album, remembered: 1.25, showRate: nil, fallback: 1.5) == 1.0)
        #expect(PlaybackRateRule.atLoad(isMusic: work, remembered: 1.25, showRate: nil, fallback: 1.5) == 1.25)
    }
}
#endif
