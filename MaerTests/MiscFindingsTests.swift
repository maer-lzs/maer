// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Synchronization
import Testing
@testable import Maer

/// Findings of the October reviews that change nothing a person sees:
/// two readers of one shape that disagree, dead values, a count that runs
/// without its removal, a load that counts as failed when it answered, a
/// mislabelled family, deletions by index after a removal, a pure rule on
/// the main actor.
struct MiscFindingsTests {
    private static func code(_ path: String) throws -> String {
        FetchAnswerTests.squeezed(try SourceTree.text(SourceTree.root.appendingPathComponent(path)))
    }

    @Test("the pure reader of positions reads numbers as the defaults hand them")
    func thePositionReaderReadsNumbers() {
        let dictionary: [String: Any] = [AppStorageKeys.localPosition("x"): [NSNumber(value: 5), NSNumber(value: 7)] as NSArray]
        #expect(ListeningStore.positions(inDictionary: dictionary)["x"] == [5, 7])
    }

    @Test("a blocked feed adopted from another device is announced as a blocked feed, not as a premium mark") @MainActor
    func aBlockedFeedIsNamed() async throws {
        let cloud = UserChoiceFakeCloud()
        let suites = ["blocked-a-\(UUID().uuidString)", "blocked-b-\(UUID().uuidString)"]
        defer { for suite in suites { UserDefaults().removePersistentDomain(forName: suite) } }
        let devices = try suites.enumerated().map { index, suite in
            let clock = Double(index + 1) * 1000
            return UserChoiceCloudSync(defaults: try #require(UserDefaults(suiteName: suite)), cloud: cloud,
                                       syncEnabled: { true }, now: { clock }, idFormSettled: { true })
        }
        let feed = "feed:blocked-\(UUID().uuidString)"
        devices[0].noteFeedBlock(feed)
        let announced = Mutex<[[String]]>([])
        let token = NotificationCenter.default.addObserver(forName: .userChoicesAdopted, object: nil, queue: nil) { note in
            let keys = PodcastShowPreferences.adoptedKeys(note.userInfo)
            announced.withLock { $0.append(keys) }
        }
        devices[1].reconcile()
        NotificationCenter.default.removeObserver(token)
        let defaults = try #require(UserDefaults(suiteName: suites[1]))
        #expect(defaults.stringArray(forKey: AppStorageKeys.blockedFeedKeys) == [feed], "the precondition: the mark was adopted")
        // Other rounds of this process announce through the same centre; the
        // adoption of this one runs in the call above.
        #expect(announced.withLock { $0.contains { $0.contains(AppStorageKeys.blockedFeedKeys) && !$0.contains("premiumClassification") } },
                "the adoption announced \(announced.withLock { $0 })")
    }

    @Test("the next episode is picked off the main actor")
    func thePickIsNonisolated() async {
        let picked = await Task.detached {
            PodcastAutoContinue.pick(shows: [], finishedItemId: "rss:feed:one", equivalentIds: { [$0] },
                                     playState: { _ in .unplayed }, lastPlayed: { _ in 0 })?.id
        }.value
        #expect(picked == nil)
    }
}
#endif
