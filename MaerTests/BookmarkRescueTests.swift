// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// An unreadable bookmark queue is rescued: every entry this build can read
/// goes out, the unreadable ones stay on the device raw, each on its own,
/// and are tried again on every read. The raw queue stays aside.
extension BookmarkQueueSuites {
@MainActor
@Suite(.serialized)
struct BookmarkRescueTests {
    private let itemId = "bookmark-rescue-item"
    private var queue: BookmarkQueue { BookmarkQueue.shared }
    private var defaults: UserDefaults { UserDefaults.standard }
    private var aside: String { CorruptStore.asideKey(AppStorageKeys.pendingBookmarkOps) }

    private func reset() {
        for key in [AppStorageKeys.pendingBookmarkOps, AppStorageKeys.refusedBookmarkOps,
                    AppStorageKeys.unreadableBookmarkOps, AppStorageKeys.rescuedBookmarkAside, aside] {
            defaults.removeObject(forKey: key)
        }
        // No server signed in, whatever another suite running beside this
        // one signed in: the operations here name none.
        queue.currentServer = { nil }
    }

    /// A create, a delete, and between them a kind this build does not know,
    /// as a newer build would leave it.
    private func create(_ time: Int) -> String { #"{"create":{"itemId":"\#(itemId)","time":\#(time),"title":"t\#(time)"}}"# }
    private func delete(_ time: Int) -> String { #"{"delete":{"itemId":"\#(itemId)","time":\#(time)}}"# }
    private func unknown(_ time: Int) -> String { #"{"move":{"itemId":"\#(itemId)","time":\#(time),"to":3}}"# }
    private func list(_ entries: [String]) -> Data { Data(("[" + entries.joined(separator: ",") + "]").utf8) }

    private func withHistory(_ body: (BookmarkQueueTests.RecordingHistory) -> Void) {
        let history = BookmarkQueueTests.RecordingHistory()
        let kept = queue.history
        queue.history = history
        defer { queue.history = kept }
        body(history)
    }

    @Test("the rule reads each entry on its own: the readable ones in their order, the unreadable one raw; no list, no rescue")
    func theRuleReadsEachEntry() throws {
        let rescue = try #require(BookmarkQueue.rescued(from: list([create(10), unknown(20), delete(30)])))
        #expect(rescue.ops == [.create(itemId: itemId, time: 10, title: "t10"), .delete(itemId: itemId, time: 30)])
        #expect(rescue.unreadable.count == 1)
        let raw = try #require(rescue.unreadable.first)
        let object = try JSONSerialization.jsonObject(with: raw) as? [String: Any]
        #expect(object?["move"] != nil, "the unreadable entry is kept as it was")
        #expect(BookmarkQueue.rescued(from: Data("not json".utf8)) == nil)
        #expect(BookmarkQueue.rescued(from: Data(#"{"create":1}"#.utf8)) == nil, "an object is no list")
    }

    @Test("points 1, 2, 3, 7: the readable entries go out, the unreadable one lies raw on its own, the raw queue stays aside byte for byte, one note in the history")
    func anUnreadableQueueIsRescued() {
        reset()
        defer { reset() }
        withHistory { history in
            let stored = list([create(10), unknown(20), delete(30)])
            defaults.set(stored, forKey: AppStorageKeys.pendingBookmarkOps)
            #expect(queue.pendingOps() == [.create(itemId: itemId, time: 10, title: "t10"), .delete(itemId: itemId, time: 30)],
                    "the two readable entries stand in the queue")
            #expect(queue.unreadableOps().count == 1, "the unreadable entry lies on its own")
            #expect(defaults.data(forKey: aside) == stored, "the raw queue stays aside, byte for byte")
            #expect(history.entries.count == 1, "one line per rescue: \(history.entries.count)")
            let entry = history.entries.first
            #expect(entry?.guardNote != nil && entry?.error == nil, "the line is a note, no failure")
            #expect(entry?.guardNote?.contains("2") == true && entry?.guardNote?.contains("1") == true,
                    "the line names both counts: \(entry?.guardNote ?? "none")")
            _ = queue.pendingOps()
            #expect(history.entries.count == 1, "a second read writes no second line")
            #expect(queue.unreadableOps().count == 1, "a second read keeps the unreadable entry once")
        }
    }

    @Test("point 1: the rescued entries are sent on the next flush")
    func theRescuedEntriesGoOut() async {
        reset()
        defer { reset() }
        let history = BookmarkQueueTests.RecordingHistory()
        let kept = queue.history
        queue.history = history
        defer { queue.history = kept }
        defaults.set(list([create(10), unknown(20)]), forKey: AppStorageKeys.pendingBookmarkOps)
        let provider = BookmarkQueueTests.HookProvider()
        await queue.flush(provider: provider)
        #expect(provider.created == [10], "the readable create went out: \(provider.created)")
        #expect(queue.pendingOps().isEmpty)
        #expect(queue.unreadableOps().count == 1, "the unreadable one stays on the device")
    }

    @Test("point 4: a queue a build before set aside is rescued once, its entries before the new ones, without doubles")
    func anEarlierAsideIsRescuedOnce() {
        reset()
        defer { reset() }
        withHistory { history in
            defaults.set(list([create(10), unknown(20), create(40)]), forKey: aside)
            defaults.set(list([create(40), delete(50)]), forKey: AppStorageKeys.pendingBookmarkOps)
            #expect(queue.pendingOps() == [.create(itemId: itemId, time: 10, title: "t10"),
                                           .create(itemId: itemId, time: 40, title: "t40"),
                                           .delete(itemId: itemId, time: 50)],
                    "the rescued entry before the new ones, the shared one once")
            #expect(queue.unreadableOps().count == 1)
            _ = queue.pendingOps()
            #expect(queue.pendingOps().count == 3, "rescued once, not again")
            #expect(history.entries.count == 1)
        }
    }

    @Test("point 5: a body that is no JSON at all: nothing rescued, kept raw, the line says no entry was readable")
    func aBodyWithoutJSON() {
        reset()
        defer { reset() }
        withHistory { history in
            let stored = Data("not json at all".utf8)
            defaults.set(stored, forKey: AppStorageKeys.pendingBookmarkOps)
            #expect(queue.pendingOps().isEmpty)
            #expect(defaults.data(forKey: aside) == stored, "the raw body stays aside")
            #expect(queue.unreadableOps() == [stored], "the body is kept on its own as well")
            #expect(history.entries.count == 1)
            #expect(history.entries.first?.guardNote != nil)
            #expect(history.entries.first?.guardNote?.contains("0") != true, "no count of zero: the line says none was readable")
        }
    }

    @Test("point 6: a new bookmark after the rescue joins the rescued ones instead of replacing them")
    func aNewBookmarkJoins() {
        reset()
        defer { reset() }
        withHistory { _ in
            defaults.set(list([create(10), unknown(20)]), forKey: AppStorageKeys.pendingBookmarkOps)
            queue.enqueue(.create(itemId: itemId, time: 60, title: "new"))
            #expect(queue.pendingOps() == [.create(itemId: itemId, time: 10, title: "t10"),
                                           .create(itemId: itemId, time: 60, title: "new")])
            #expect(queue.unreadableOps().count == 1)
        }
    }

    @Test("point 8: the unreadable entry is tried on every read; once readable it joins the queue exactly once, not twice, and the marker locks nothing")
    func theUnreadableEntryIsTriedAgain() {
        reset()
        defer { reset() }
        withHistory { _ in
            defaults.set(list([create(10), unknown(20)]), forKey: AppStorageKeys.pendingBookmarkOps)
            _ = queue.pendingOps()
            #expect(queue.unreadableOps().count == 1)
            // A newer build would know the kind; here the raw entry is
            // replaced by one this build reads, as that build would read it.
            defaults.set([Data(delete(20).utf8)], forKey: AppStorageKeys.unreadableBookmarkOps)
            #expect(queue.pendingOps() == [.create(itemId: itemId, time: 10, title: "t10"),
                                           .delete(itemId: itemId, time: 20)], "the entry now readable joins the queue")
            #expect(queue.unreadableOps().isEmpty, "and leaves the unreadable ones")
            #expect(queue.pendingOps().count == 2, "exactly once, nothing twice")
        }
    }

    @Test("point 9: a second set aside keeps the remains of the first")
    func aSecondSetAsideKeepsTheFirst() {
        reset()
        defer { reset() }
        withHistory { history in
            defaults.set(list([create(10), unknown(20)]), forKey: AppStorageKeys.pendingBookmarkOps)
            _ = queue.pendingOps()
            defaults.set(list([unknown(30), create(40)]), forKey: AppStorageKeys.pendingBookmarkOps)
            #expect(queue.pendingOps() == [.create(itemId: itemId, time: 40, title: "t40")],
                    "the readable entry of the second queue stands")
            #expect(queue.unreadableOps().count == 2, "the remains of the first stay beside the second's")
            #expect(history.entries.count == 2, "one line per rescue")
        }
        // An earlier aside not yet rescued is rescued before a new one replaces it.
        reset()
        withHistory { _ in
            defaults.set(list([create(10), unknown(20)]), forKey: aside)
            defaults.set(list([unknown(30), create(40)]), forKey: AppStorageKeys.pendingBookmarkOps)
            #expect(queue.pendingOps() == [.create(itemId: itemId, time: 10, title: "t10"),
                                           .create(itemId: itemId, time: 40, title: "t40")])
            #expect(queue.unreadableOps().count == 2)
        }
    }
}
}
#endif
