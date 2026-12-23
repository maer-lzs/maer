// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The podcast and the radio tab compute at a switch only when their content
/// changed (the radio tab also after a minute, it fetches from far); a change
/// while hidden computes when the tab appears.
struct TabRecomputeGateTests {
    typealias Step = (shown: Bool, content: String, at: TimeInterval)

    /// A tab's `.task(id:)` as SwiftUI runs it, with the tab's key and gate.
    static func run(_ steps: [Step], key: (Bool, String) -> String, staleAfter: TimeInterval?) -> [String] {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        var current: String?
        var last: (content: String, at: Date)?
        var computed: [String] = []
        for step in steps {
            let now = start.addingTimeInterval(step.at)
            let next = key(step.shown, step.content)
            guard next != current else { continue }
            current = next
            guard TabRecomputeGate.shouldCompute(isActive: step.shown, content: step.content, lastComputed: last,
                                                 now: now, staleAfter: staleAfter) else { continue }
            computed.append(step.content)
            last = (step.content, now)
        }
        return computed
    }

    static func podcasts(_ steps: [Step]) -> [String] {
        run(steps, key: { PodcastsTabKeys.taskExtra(isActive: $0, content: $1) }, staleAfter: nil)
    }

    static func radio(_ steps: [Step]) -> [String] {
        run(steps, key: { RadioTabKeys.taskKey(isActive: $0, activeItemId: $1) }, staleAfter: RadioTabKeys.staleAfter)
    }

    static let hiddenChange: [Step] = [(true, "A", 0), (false, "A", 2), (false, "B", 4), (true, "B", 6)]

    @Test("podcasts: a change while the tab is hidden computes when it appears")
    func podcastsChangeWhileHidden() {
        #expect(Self.podcasts(Self.hiddenChange) == ["A", "B"])
    }

    @Test("radio: a change while the tab is hidden computes when it appears")
    func radioChangeWhileHidden() {
        #expect(Self.radio(Self.hiddenChange) == ["A", "B"])
    }

    @Test("podcasts compute from what the device holds: no age, ten switches and one after two minutes compute once")
    func podcastsHaveNoAge() {
        var steps: [Step] = []
        for i in 0..<10 { steps += [(true, "A", Double(i) * 5), (false, "A", Double(i) * 5 + 2)] }
        steps.append((true, "A", 170))
        #expect(Self.podcasts(steps) == ["A"])
    }

    @Test("radio fetches from far: a switch without a change after a minute computes again, before it does not")
    func radioAfterAMinute() {
        #expect(Self.radio([(true, "A", 0), (false, "A", 30), (true, "A", 60)]) == ["A", "A"])
        #expect(Self.radio([(true, "A", 0), (false, "A", 30), (true, "A", 59)]) == ["A"])
    }

    @Test("the podcast tab's content follows the lock index and stays with it")
    func podcastsContentFollowsTheLocks() {
        var signed = FeedLockIndex()
        signed.signedIn = ["feeds.example.org/a.xml"]
        let plain = PodcastsTabKeys.content(hiddenRevision: 0, pinchflatFolded: false, premiumFolded: false,
                                            sort: "s", locks: FeedLockIndex().contentKey)
        let locked = PodcastsTabKeys.content(hiddenRevision: 0, pinchflatFolded: false, premiumFolded: false,
                                             sort: "s", locks: signed.contentKey)
        #expect(plain != locked, "a new sign-in reaches the paid shows")
        var again = FeedLockIndex()
        again.signedIn = ["feeds.example.org/a.xml"]
        #expect(again.contentKey == signed.contentKey, "the same index built again is another content")
        var other = FeedLockIndex()
        other.manual = ["feeds.example.org/a.xml"]
        #expect(other.contentKey != signed.contentKey, "the same key in another set is another index")
    }
}
#endif
