// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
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

    @Test("dead values are gone", .needsTheSources, arguments: [
        ("Sources/Models/PodcastWorkOrder.swift", "_ = newestFirst"),
        ("Sources/Views/Podcasts/PodcastHelpers.swift", "_ = position"),
        ("Sources/Views/Radio/RadioView.swift", "nationalCountryName"),
        ("Sources/Views/Radio/RadioView.swift", "radioNationalCountryName"),
        ("Sources/Models/AppStorageKeys.swift", "radioNationalCountryName"),
        ("Sources/Models/UserChoiceSync.swift", "radioNationalCountryName"),
        ("Sources/Views/Radio/RadioComponents.swift", "enum Host"),
    ])
    func deadValuesAreGone(path: String, dead: String) throws {
        #expect(!(try Self.code(path).contains(dead)), "\(path) still holds \(dead)")
    }

    @Test("the cover sweep counts only what it removed", .needsTheSources)
    func theSweepCountsRemovals() throws {
        #expect(!(try Self.code("Sources/Networking/ImageCache.swift")
            .contains("try? fm.removeItem(at: entry.url) total -= entry.size evicted += 1")))
    }

    @Test("the live row of public broadcasters is loaded when its search answered", .needsTheSources)
    func theLiveRowIsLoadedWhenAnswered() throws {
        #expect(!(try Self.code("Sources/Providers/OERRLiveStore.swift").contains("loaded = merged.count > seed.count")))
    }

    @Test("a blocked feed adopted from another device is named as such", .needsTheSources)
    func aBlockedFeedIsNamed() throws {
        let text = try Self.code("Sources/Networking/UserChoiceCloudSync.swift")
        #expect(!text.contains("listKey: AppStorageKeys.blockedFeedKeys) premiumTouched = true"))
    }

    @Test("a deletion by offsets takes the ids before it removes", .needsTheSources, arguments: [
        ("Sources/Views/LocalFilesView.swift", "for index in offsets { library.delete(id: library.entries[index].id) }"),
        ("Sources/Views/PodcastSourceView.swift", "for index in offsets { podcastUnsubscribe(subs.shows[index]) }"),
    ])
    func deletionsTakeTheIdsFirst(path: String, old: String) throws {
        #expect(!(try Self.code(path).contains(old)))
    }

    @Test("the pick of the next episode is pure, off the main actor", .needsTheSources)
    func thePickIsNonisolated() throws {
        #expect(try Self.code("Sources/Views/Podcasts/PodcastAutoContinue.swift").contains("nonisolated static func pick("))
    }
}
#endif
