// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// A tab switch draws only the tabs it changes. Measured on a
/// device (3.11.3, 55 switches): Start's body in every switch, also between
/// two other tabs, because the six push actions came down the environment
/// as new closures at every switch. Now each is a value keyed by its tab.
@MainActor
struct TabSwitchBodyTests {
    /// Records every push: the route's type and the tab it went to.
    final class RecordingPusher: TabPusher {
        var pushed: [(type: String, tab: MediaType)] = []
        func push<Value: Hashable>(_ value: Value, to tab: MediaType) {
            pushed.append((String(describing: Value.self), tab))
        }
    }

    // MARK: - The value

    @Test("two actions with the same key are equal, whatever they do; two keys are not")
    func actionsCompareByTheirKey() {
        var ran: [String] = []
        let first = KeyedAction<Int>(key: "tab.home") { ran.append("first \($0)") }
        let second = KeyedAction<Int>(key: "tab.home") { ran.append("second \($0)") }
        let other = KeyedAction<Int>(key: "tab.music") { ran.append("other \($0)") }
        #expect(first == second, "the same tab made anew is a change for SwiftUI")
        #expect(first != other)
        first(1)
        second(2)
        #expect(ran == ["first 1", "second 2"], "an action runs what it was made with")
    }

    @Test("the key of a tab names the tab, and no two tabs share one")
    func everyTabHasItsKey() {
        let keys = MediaType.allCases.map(TabPushSet.key)
        #expect(Set(keys).count == MediaType.allCases.count, "\(keys)")
        #expect(!keys.contains(""), "a tab's key is the key of the default action")
    }

    // MARK: - Each way into exactly its tab

    @Test("every push way of a tab pushes into exactly that tab", arguments: MediaType.allCases)
    func everyWayPushesIntoItsTab(_ tab: MediaType) {
        let pusher = RecordingPusher()
        let pushes = TabPushSet(tab: tab, pusher: pusher)
        pushes.podcast(.history)
        pushes.book("book-1")
        pushes.freeAudiobooks(.area)
        pushes.libraryList(.allBooks)
        pushes.music(.albums)
        pushes.radio(.genre(tag: "jazz", title: "Jazz"))
        #expect(pusher.pushed.map(\.type) == ["PodcastRoute", "String", "FreeAudiobooksRoute",
                                              "LibraryListRoute", "MusicRoute", "RadioRoute"],
                "a way pushed nothing or the wrong route")
        #expect(pusher.pushed.allSatisfy { $0.tab == tab }, "\(pusher.pushed)")
        #expect(pushes.podcast == TabPushSet(tab: tab, pusher: RecordingPusher()).podcast,
                "the same tab gives an equal action at the next switch")
    }

    @Test("Start, Music, Start, then a push from the action of the first switch lands in Start's path as it is now")
    func anEarlierActionPushesIntoTheCurrentPath() {
        // The path lives outside the view value, as `@State` does; the
        // action reads it when it runs. SwiftUI may keep the action of an
        // earlier switch, since it is equal to the new one.
        final class Paths: TabPusher {
            var paths: [MediaType: [String]] = [:]
            func push<Value: Hashable>(_ value: Value, to tab: MediaType) {
                paths[tab, default: []].append("\(value)")
            }
        }
        let store = Paths()
        let firstStart = TabPushSet(tab: .home, pusher: store)
        firstStart.podcast(.history)
        _ = TabPushSet(tab: .music, pusher: store)
        let secondStart = TabPushSet(tab: .home, pusher: store)
        #expect(firstStart.podcast == secondStart.podcast)
        firstStart.book("book-1")
        #expect(store.paths[.home] == ["history", "book-1"], "\(store.paths)")
        #expect(store.paths[.music] == nil, "a push of Start went to another tab")
    }

    // MARK: - What a listen changes

    @Test("Listen Again is read again after a listen and after a hidden tile, and not without")
    func listenAgainFollowsAListen() {
        let base = ListenAgainKey.home(albums: ["a", "b"], continued: ["c"], radio: ["r"], revision: 3, hidden: 1)
        #expect(base == ListenAgainKey.home(albums: ["a", "b"], continued: ["c"], radio: ["r"], revision: 3, hidden: 1),
                "the same holdings read again at every switch")
        #expect(base != ListenAgainKey.home(albums: ["a", "b"], continued: ["c"], radio: ["r"], revision: 4, hidden: 1),
                "a listen does not bring its title to the front")
        #expect(base != ListenAgainKey.home(albums: ["b", "a"], continued: ["c"], radio: ["r"], revision: 3, hidden: 1),
                "a newer album on the shelf keeps the old order")
        #expect(base != ListenAgainKey.home(albums: ["a", "b"], continued: ["c"], radio: ["r"], revision: 3, hidden: 2),
                "a removed tile stays")
        #expect(base != ListenAgainKey.home(albums: ["a", "b"], continued: ["c"], radio: ["s", "r"], revision: 3, hidden: 1),
                "a new station stays out")
        let music = ListenAgainKey.music(heard: ["a"], revision: 3)
        #expect(music == ListenAgainKey.music(heard: ["a"], revision: 3))
        #expect(music != ListenAgainKey.music(heard: ["a"], revision: 4), "a listen leaves the music row as it was")
    }

    // MARK: - Fences

    static func text(_ path: String) throws -> String {
        try String(contentsOf: SourceTree.root.appendingPathComponent(path), encoding: .utf8)
    }

    /// The code from `start` to the end of its declaration at four spaces.
    static func slice(_ text: String, from start: String) -> String {
        guard let begin = text.range(of: start) else { return "" }
        let rest = text[begin.lowerBound...]
        guard let end = rest.range(of: "\n    }\n") else { return String(rest) }
        return String(rest[..<end.upperBound])
    }

    // MARK: - Tear probes of the fences

}
#endif
