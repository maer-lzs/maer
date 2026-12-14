// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// A moment is booked only for a write that landed, and an apply that does
/// not know its own stock does nothing. Before this, a locked keychain
/// listed as nil became "empty", every arriving entry was written (failing
/// silently) and stamped with the newer moment, and the old secret won every
/// merge from then on. The keychain write is handed in so it can fail here.
struct PodcastFeedAuthApplyTests {
    private func suite() -> (UserDefaults, String) {
        let name = "feed-auth-apply-\(UUID().uuidString)"
        return (UserDefaults(suiteName: name)!, name)
    }

    private func stamps(_ defaults: UserDefaults) -> [String: Double] {
        (defaults.dictionary(forKey: PodcastFeedAuth.stampsKey) as? [String: Double]) ?? [:]
    }

    private let entry = FeedAuthBlock.Entry(credentials: .init(user: "u", password: "p"), at: 1_700_000_000_000)

    @Test("an apply without own stock does nothing: no write, no stamp")
    func applyWithoutOwnStockDoesNothing() {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        var writes = 0
        PodcastFeedAuth.apply(["feed-a": entry], mine: nil, defaults: defaults,
                              writing: { _, _ in writes += 1; return true })
        #expect(writes == 0, "nothing may be written when the keychain could not be listed")
        #expect(stamps(defaults).isEmpty, "nothing may be stamped either")
    }

    @Test("only a successful write is stamped; a failed one leaves the moment as it is")
    func onlyALandedWriteIsStamped() {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(["feed-a": 1_600_000_000_000.0], forKey: PodcastFeedAuth.stampsKey)
        PodcastFeedAuth.apply(["feed-a": entry], mine: [:], defaults: defaults,
                              writing: { _, _ in false })
        #expect(stamps(defaults)["feed-a"] == 1_600_000_000_000, "a failed write keeps the old moment")
        PodcastFeedAuth.apply(["feed-a": entry], mine: [:], defaults: defaults,
                              writing: { _, _ in true })
        #expect(stamps(defaults)["feed-a"] == 1_700_000_000_000, "a landed write books the entry's moment")
        // What already matches is left alone, and not re-stamped.
        var writes = 0
        PodcastFeedAuth.apply(["feed-a": entry], mine: ["feed-a": entry], defaults: defaults,
                              writing: { _, _ in writes += 1; return true })
        #expect(writes == 0)
    }

    @Test("the own input: without a landed write no new moment")
    func ownEditStampsOnlyALandedWrite() {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(["feed-b": 1_600_000_000_000.0], forKey: PodcastFeedAuth.stampsKey)
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        PodcastFeedAuth.set(feedKey: "feed-b", user: "u", password: "p", now: now, defaults: defaults,
                            writing: { _, _, _ in false })
        #expect(stamps(defaults)["feed-b"] == 1_600_000_000_000, "the moment stays when the write failed")
        PodcastFeedAuth.set(feedKey: "feed-b", user: "u", password: "p", now: now, defaults: defaults,
                            writing: { _, _, _ in true })
        #expect(stamps(defaults)["feed-b"] == 1_700_000_000_000)
    }

    @Test("a login put back after a failed add keeps its own moment, so a newer one of another device still wins")
    func aLoginPutBackKeepsItsMoment() {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(["feed-c": 1_600_000_000_000.0], forKey: PodcastFeedAuth.stampsKey)
        PodcastFeedAuth.putBack(feedKey: "feed-c", user: "u", password: "good", momentMs: 1_600_000_000_000,
                                defaults: defaults, writing: { _, _, _ in true })
        #expect(stamps(defaults)["feed-c"] == 1_600_000_000_000, "the login put back is stamped as written now")
    }

    @Test("Fence: the add button puts a login back with the moment it had", .needsTheSources)
    func theButtonPutsBackWithTheMoment() throws {
        let page = try FetchAnswerTests.squeezedSource("Sources/Views/PodcastSourceView.swift")
        #expect(page.contains("PodcastFeedAuth.moment(feedKey: feedKey)") && page.contains("PodcastFeedAuth.putBack("),
                "a login put back is stamped as written now")
    }

    @Test("a stamp store that does not read is set aside before the next stamp")
    func anUnreadableStampStoreIsSetAside() {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set("form of a later build", forKey: PodcastFeedAuth.stampsKey)
        PodcastFeedAuth.apply(["feed-a": entry], mine: [:], defaults: defaults, writing: { _, _ in true })
        #expect(defaults.string(forKey: CorruptStore.asideKey(PodcastFeedAuth.stampsKey)) == "form of a later build",
                "the next stamp wrote over a store it could not read")
        #expect(stamps(defaults)["feed-a"] == 1_700_000_000_000, "the new moment did not land")
    }
}
#endif
