// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import AVFoundation
import Foundation
import Testing
@testable import Maer

/// The cleanup of 3.9: small debts the readers found, each with its witness.
@Suite(.ownStores)
struct CleanupThreeNineTests {
    private static func raw(_ path: String) throws -> String {
        try String(contentsOf: SourceTree.root.appendingPathComponent(path), encoding: .utf8)
    }

    @Test("the own last claim under another id of this device is no foreign hint; a claim of another moment still is")
    func ownClaimIsNoHint() {
        let now = 1_000_000.0
        let own = PlaybackClaim(deviceId: "lasting-id", itemId: "rss:f:ep", t: now - 1_000, title: "Ep", deviceName: "iPhone")
        #expect(PlaybackClaimRules.hintClaim(claim: own, ownDeviceId: "spare-id", ownLast: own, nowMs: now) == nil,
                "this device's own claim, read back under its other id")
        var later = own
        later.t = now - 500
        #expect(PlaybackClaimRules.hintClaim(claim: later, ownDeviceId: "spare-id", ownLast: own, nowMs: now) == later,
                "another moment is another device's claim")
        #expect(PlaybackClaimRules.hintClaim(claim: own, ownDeviceId: "spare-id", ownLast: nil, nowMs: now) == own)
    }

    @Test("the runner knows its own last claim again when the lasting device id gives way to the spare one") @MainActor
    func readersHandTheOwnClaim() {
        AppStorageKeys.set(true, for: AppStorageKeys.podcastICloudSync)
        let carrier = ClaimCarrierTests.RecordingCarrier()
        let id = ClaimUnknownIdTests.Box()
        id.id = "lasting-id"
        let sync = PlaybackClaimSync(carrier: carrier, deviceId: { id.id }, deviceName: { "iPhone" }, now: { 1_000_000 })
        sync.claim(itemId: "rss:f:ep", position: 12, playAt: 1_000_000)
        #expect(sync.lastOwnClaim?.deviceId == "lasting-id", "the precondition: the runner wrote its claim")
        id.id = "spare-id"
        sync.poll()
        #expect(sync.hint == nil, "this device's own claim came back as another device's")
    }

    @Test("an unsubscribed show leaves no device keys behind; what travels stays") @MainActor
    func unsubscribeForgetsDeviceKeys() throws {
        let suite = "cleanup-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let show = "feed:example"
        let local = ["podcastAutoDownload.", "podcastAutoDownloadMode.", "podcastAutoDownloadSince.",
                     "podcastAutoDownloadKeep.", "podcastUpNextAddSince.", "podcastAutoDownloadError."]
        for key in local { defaults.set("x", forKey: key + show) }
        defaults.set("newest", forKey: PodcastAutoDownload.directionKey(show))
        PodcastAutoDownload.forgetLocal(show, defaults: defaults)
        for key in local { #expect(defaults.object(forKey: key + show) == nil, "\(key) stays") }
        #expect(defaults.string(forKey: PodcastAutoDownload.directionKey(show)) == "newest", "the direction travels and stays")
    }

    @Test("both ways a show is unsubscribed forget its device keys, and only its own", arguments: [true, false]) @MainActor
    func bothUnsubscribesForget(byHand: Bool) async throws {
        let (subs, defaults, cleanup) = try await OwnSubscriptions.storeAndDefaults()
        defer { cleanup() }
        let left = OwnSubscriptions.show(try #require(URL(string: "https://left.example/feed")), title: "Left")
        let kept = OwnSubscriptions.show(try #require(URL(string: "https://kept.example/feed")), title: "Kept")
        subs._seedForUITest([left, kept])
        for show in [left, kept] { defaults.set("x", forKey: "podcastAutoDownloadKeep." + show.id) }
        if byHand {
            subs.unsubscribe(id: left.id, notesCloud: false)
        } else {
            await subs.adoptCloudSubscriptions(added: [], removed: [PodcastIdentity.feedKey(left.feedURL)]).value
        }
        #expect(subs.shows.map(\.id) == [kept.id], "the precondition: the show left")
        #expect(defaults.object(forKey: "podcastAutoDownloadKeep." + left.id) == nil, "the device key of the show stays")
        #expect(defaults.object(forKey: "podcastAutoDownloadKeep." + kept.id) != nil, "another show lost its device key")
    }

    @Test("a file of widget rows that does not read is told apart from no file, and gives no rows", .ownWidgetFiles)
    func continueRowsLog() throws {
        #expect(ContinueRows.readFile() == .absent)
        try Data("no rows".utf8).write(to: try #require(ContinueRows.url))
        #expect(ContinueRows.readFile() == .unreadable, "a broken file reads as no file")
        #expect(ContinueRows.load() == nil)
        #expect(!ContinueRows.mayCut(ContinueRows.readFile()), "a cut would write over the broken file")
        try Data(#"{"rows":[],"passAtMs":5}"#.utf8).write(to: try #require(ContinueRows.url))
        #expect(ContinueRows.readFile() == .rows(ContinueRows(rows: [], passAtMs: 5)))
    }

    @Test("a tight tab bar names the source it cuts")
    func carTabsNameTheCut() {
        let tight = CarPlayLayout.tabs(audiobooks: true, podcasts: true, music: true, radio: false, maximumTabCount: 3)
        #expect(tight.tabs == [.start, .audiobooks, .podcasts])
        #expect(tight.cut == [.music])
        let roomy = CarPlayLayout.tabs(audiobooks: true, podcasts: true, music: true, radio: true, maximumTabCount: 5)
        #expect(roomy.cut.isEmpty)
    }

    @Test("the outcome of the sound filter goes with its item: a new item at the freed address is never taken for it") @MainActor
    func soundAttachHoldsTheItem() throws {
        let address = try #require(URL(string: "file:///no-sound.wav"))
        var mark: PlayerViewModel.SoundAttachMark?
        weak var item: AVPlayerItem?
        autoreleasepool {
            let made = AVPlayerItem(url: address)
            item = made
            mark = PlayerViewModel.SoundAttachMark(item: made, outcome: .noAudioTrack)
            #expect(mark?.item === made)
        }
        #expect(item == nil, "the outcome keeps its item alive")
        #expect(mark?.item == nil, "the outcome still names an item that is gone")
    }

    @Test("the decision pattern lets a one-digit date through on purpose")
    func oneDigitDatesPass() {
        #expect(!ProjectFileIntegrityTests.decisionWords(in: "decided 06.09.").isEmpty)
        #expect(ProjectFileIntegrityTests.decisionWords(in: "decided 6.9.").isEmpty,
                "one-digit dates pass on purpose, so a reference like 'see 3.5.' is no decision")
    }
}
#endif
