// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// A feed that parses as a valid show without
/// episodes SAYS so when subscribing. The subscription happens anyway.
///
/// The rule is pure because it weighs three facts, none of which belongs to a
/// view, and because there are THREE subscription paths (settings page,
/// cards/show page, catalog page) that already do not do the same today.
/// The notice is therefore created in the store and shown in ONE
/// place.
struct PodcastSubscribeNoticeTests {
    @Test("Only the first own subscribing to an episode-less feed says anything")
    func onlyAFirstOwnSubscribeOfAnEmptyFeedSpeaks() {
        #expect(PodcastSubscribeNotice.shouldTell(episodeCount: 0, isSingleUserAct: true,
                                                  isFirstSubscribe: true))
        // With episodes there is nothing to say.
        #expect(!PodcastSubscribeNotice.shouldTell(episodeCount: 1, isSingleUserAct: true,
                                                   isFirstSubscribe: true))
        // From the account or from gpodder: nobody's tap, so no notice
        // out of nothing. AND the import: the person acts, but not on
        // THIS feed. It runs over hundreds and reports its own
        // summary; an alert per feed would have named the last empty one
        // and kept quiet about the others. The first version borrowed
        // `notesCloud` for that and warned that the two could diverge;
        // they already had, exactly at the import.
        #expect(!PodcastSubscribeNotice.shouldTell(episodeCount: 0, isSingleUserAct: false,
                                                   isFirstSubscribe: true))
        // Re-subscribing MERGES with the cache, so a thin
        // second parse loses nothing and is worth no notice.
        #expect(!PodcastSubscribeNotice.shouldTell(episodeCount: 0, isSingleUserAct: true,
                                                   isFirstSubscribe: false))
    }

    /// The sentence is in the catalog, with a German translation. Without this case
    /// a missing translation shows up only on the device, and there
    /// English then appears in a German app.
    @Test("The sentence is translated", .needsTheSources)
    func theSentenceIsTranslated() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: root.appendingPathComponent("Sources/Localizable.xcstrings"))
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let strings = json?["strings"] as? [String: Any]
        let entry = strings?["Subscribed. This feed has no episodes yet."] as? [String: Any]
        let de = ((entry?["localizations"] as? [String: Any])?["de"] as? [String: Any])?["stringUnit"]
            as? [String: Any]
        #expect(de?["state"] as? String == "translated")
        #expect((de?["value"] as? String)?.isEmpty == false)
        // No dashes in user text, as everywhere.
        #expect((de?["value"] as? String)?.contains("—") == false)
    }
}
#endif
