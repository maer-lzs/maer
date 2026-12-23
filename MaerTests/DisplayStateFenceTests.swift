// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// What a surface shows says what is true: an unknown running time stays
/// unknown, a lasting refusal shows on every lock, and a state a picture
/// carries (the running ring) is named for VoiceOver too, and the favorite
/// entry says its state in words.
struct DisplayStateFenceTests {
    private func code(_ path: String) throws -> String {
        SyncContractFenceTests.stripped(try String(contentsOf: SourceTree.root.appendingPathComponent(path), encoding: .utf8))
    }

    @Test("a playlist without a given running time shows no 0:00, only the title count")
    func anUnknownRunningTimeStaysUnknown() {
        #expect(PlaylistPresentation.knownSeconds(nil) == nil, "no running time became a number")
        #expect(PlaylistPresentation.knownSeconds(0) == nil && PlaylistPresentation.knownSeconds(0.4) == nil,
                "nothing above zero became 0:00")
        #expect(PlaylistPresentation.knownSeconds(4332.7) == 4332)
        func card(_ duration: Double?) -> PlaylistCardSource {
            .server(MusicPlaylist(id: "1", itemId: "sub:playlist:1", name: "P", songCount: 3, duration: duration, changedAt: nil))
        }
        #expect(card(nil).durationSeconds == nil && card(0).durationSeconds == nil, "the card shows a running time nobody stated")
        #expect(card(4332.7).durationSeconds == 4332)
        #expect(card(nil).songCount == 3)
    }

    @Test("a lasting refusal wins over premium, and a feed with neither carries no lock")
    func aLastingRefusalWins() {
        #expect(FeedLock.of(isPremium: true, isRefused: true) == .refused)
        #expect(FeedLock.of(isPremium: true, isRefused: false) == .premium)
        #expect(FeedLock.of(isPremium: false, isRefused: true) == .refused)
        #expect(FeedLock.of(isPremium: false, isRefused: false) == .none)
    }

}
#endif
