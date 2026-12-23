// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// An unsubscribe with the sync switched off is recorded, because the round
/// after the switch-on cannot derive it: a subscription missing in the store
/// may as well not be adopted yet. Without the record the older statement of
/// the account wins and brings the show back.
struct SubscriptionRemovalRecordTests {
    @Test("A recorded removal is spoken")
    func arecordedRemovalIsStated() {
        let pending = SubscriptionRemovalRecord.pending(recorded: ["feed-a": 100],
                                                        subscribedKeys: [])
        #expect(pending == ["feed-a": 100])
    }

    /// The actual safeguard: whoever unsubscribes with the sync switched off
    /// and THEN subscribes again must not be overtaken by their own older
    /// statement.
    @Test("A new subscription of the same address deletes the statement")
    func aFreshSubscribeSilencesTheRecord() {
        let pending = SubscriptionRemovalRecord.pending(recorded: ["feed-a": 100, "feed-b": 100],
                                                        subscribedKeys: ["feed-a"])
        #expect(pending == ["feed-b": 100])
    }

    @Test("What the cloud already carries is forgotten")
    func whatTheCloudCarriesIsForgotten() {
        let settled = SubscriptionRemovalRecord.settled(
            recorded: ["same": 100, "newer": 100, "older": 100],
            cloudRemovalTimes: ["same": 100, "newer": 200, "older": 50])
        // At least as new: another device may have removed the same show
        // later, then its statement says the same with the better time.
        #expect(settled == ["same", "newer"])
    }

    @Test("Without a statement in the cloud the record stays")
    func withoutACloudStatementTheRecordStays() {
        #expect(SubscriptionRemovalRecord.settled(recorded: ["feed-a": 100],
                                                  cloudRemovalTimes: [:]).isEmpty)
        // And a SUBSCRIPTION in the cloud is no removal: the caller passes in
        // only removals, but the case pins down that an empty
        // list consumes nothing.
        #expect(SubscriptionRemovalRecord.settled(recorded: ["feed-a": 100],
                                                  cloudRemovalTimes: ["another": 999]).isEmpty)
    }

    /// A subscription with a stamp that is not in the store is not adopted
    /// yet or failed to load: the runner never speaks a removal of its own
    /// making. What the person unsubscribed with the sync off it speaks from
    /// the record, once.
    @Test("a subscription missing here is never spoken as a removal; an unsubscribe with the sync off is, and only once")
    @MainActor
    func theDerivationStaysRefused() throws {
        let suite = "removal-record-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        let feed = "https://feed.example/show.xml"
        let feedKey = PodcastIdentity.feedKey(feed)
        let key = UserChoiceCatalog.subscriptionPrefix + feedKey
        let cloud = UserChoiceFakeCloud()
        var isOn = true
        var clock = 1_000.0
        let sync = UserChoiceCloudSync(defaults: defaults, cloud: cloud, syncEnabled: { isOn },
                                       now: { clock += 1; return clock }, idFormSettled: { true })
        func statement() -> UserChoiceEntry? {
            UserChoiceEntry.from(plist: (cloud.storage[UserChoiceCloudSync.blobKey] as? [String: Any])?[key])
        }
        sync.localSubscriptions = { [feedKey: feed] }
        sync.noteSubscription(feedURL: feed, subscribed: true)
        #expect(statement()?.value == .string(feed) && sync.localStamps()?[key] != nil,
                "the precondition: the subscription is spoken and stamped")

        // The store lost it without the person, and the document does not
        // hold it: a removal made up from the stamp would stand there now.
        sync.localSubscriptions = { [:] }
        cloud.storage[UserChoiceCloudSync.blobKey] = [String: Any]()
        sync.reconcile()
        #expect(statement() == nil, "a removal was made up from the stamp")

        isOn = false
        sync.noteSubscription(feedURL: feed, subscribed: false)
        #expect(statement() == nil, "the precondition: nothing goes out with the sync off")
        isOn = true
        sync.reconcile()
        let spoken = try #require(statement(), "the unsubscribe with the sync off was lost")
        #expect(spoken.value == nil && !spoken.unknownKind, "\(spoken)")

        // Said once: the record is used up, a document without the removal
        // gets no second one.
        sync.reconcile()
        cloud.storage[UserChoiceCloudSync.blobKey] = [String: Any]()
        sync.reconcile()
        #expect(statement() == nil, "the used up record is spoken again and again")
    }
}
#endif
