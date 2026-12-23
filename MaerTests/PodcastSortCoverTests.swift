// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import UIKit
@testable import Maer

/// A show's sort holds, an episode without a picture shows the show's, and
/// an image view never shows the picture of an address it left.
struct PodcastSortCoverTests {
    private static func source(_ relative: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        return SyncContractFenceTests.stripped(try String(contentsOf: root.appendingPathComponent(relative), encoding: .utf8))
    }

    // MARK: - The cover

    /// The cases live in `Fixtures/Shared/abos/sort-cover.json`, read by
    /// Swift and Kotlin alike: an empty address is no picture, then the
    /// show's counts, and nothing at all is the placeholder, honestly.
    nonisolated static let cover = SharedCases.cases("sort-cover")

    @Test("shared cases: sort-cover carries six cases")
    func coverCasesLoaded() {
        #expect(Self.cover.count == 6)
    }

    @Test("shared cases: an empty image is none, then the show image applies, per case as the file says", arguments: cover)
    func anEmptyImageIsNoImage(_ c: SharedCase) throws {
        let input = try c.value("input")
        let expect = c["expect"]?.string
        switch c.ask {
        case "source":
            #expect(PodcastCover.source(episodeImage: input["episodeImage"]?.string,
                                        showArtwork: input["showArtwork"]?.string) == expect, "\(c.slug)")
        case "present":
            #expect(PodcastCover.present(input.string) == expect, "\(c.slug)")
        default:
            Issue.record("\(c.slug): unknown ask \(c.ask)")
        }
    }

    // MARK: - The sort

    @Test("Sorting: stored and read under the same identifier; the state decides whether it is read")
    func theSortIsReadWhereItIsWritten() throws {
        let suite = "podcastsort-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var oldestFirst = PodcastShowPreferences.default
        oldestFirst.newestFirst = false
        oldestFirst.save(showId: "rss:abc", mode: .subscribed, defaults: defaults)
        #expect(PodcastShowPreferences.load(showId: "rss:abc", mode: .subscribed, defaults: defaults).newestFirst == false)
        // A page that appears before the stores loaded reads as browsed and
        // gets the default; only reading again once it is subscribed finds
        // the choice. That is why the page reads per id AND state.
        #expect(PodcastShowPreferences.load(showId: "rss:abc", mode: .browsed, defaults: defaults).newestFirst
                == PodcastShowPreferences.default.newestFirst)
        // Another key does not find it: the reason the page reads and
        // writes under ONE id.
        #expect(PodcastShowPreferences.load(showId: "https://feed.example/rss", mode: .subscribed,
                                            defaults: defaults).newestFirst == PodcastShowPreferences.default.newestFirst)
    }

    // MARK: - The image of a previous address

    @Test("Image: a load whose address has changed writes nothing, neither a picture nor that there is none")
    func aCancelledLoadWritesNothing() {
        let picture = Artwork.Answer(image: UIImage(), pot: "net")
        func lands(_ answer: Artwork.Answer?, left: Bool, absent: Bool = false) -> String {
            switch CoverLanding.of(answer, isCancelled: left, isAbsent: absent) {
            case .left: "nothing"
            case .missing(let pot): "none:\(pot)"
            case .shown(let shown): shown.image === picture.image ? "picture:\(shown.pot)" : "another picture"
            }
        }
        #expect(lands(picture, left: true) == "nothing")
        #expect(lands(nil, left: true, absent: true) == "nothing")
        #expect(lands(picture, left: false) == "picture:net")
        #expect(lands(nil, left: false, absent: true) == "none:memo")
        #expect(lands(nil, left: false) == "none:")
    }
}
#endif
