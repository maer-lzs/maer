// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// What an item carries when it travels to another device: enough to be
/// SHOWN there without any local stock. Taken at the moment the item is at
/// hand, on the device that has it. Travels with playlist entries; the
/// same shape the claim and the listening rows will speak.
///
/// Never a server address with a token in it: the cover travels only when
/// its address is public (catalogue, radio). A server cover is derived on
/// the device that has the server.
nonisolated struct CarriedItem: Codable, Hashable, Sendable {
    var id: String
    var title: String
    /// Artist, author or show, whatever the source calls it.
    var subtitle: String?
    /// Seconds, when the source states one. Only a finite number of seconds
    /// from zero up is carried: the rows' encoder throws at NaN and infinity
    /// before the transaction, and the whole write of the lists was lost.
    var duration: Double? {
        didSet { if let duration, !Self.isSeconds(duration) { self.duration = nil } }
    }
    /// A public cover address, or nil.
    var coverURL: String?
    /// The namespace of the id (`lva:`, `sub:` …), or `library` for a
    /// server audiobook id without one.
    var source: String

    /// A picture of the person's server that an earlier build kept with its
    /// access loses it here; the image cache finds it under the same name.
    /// Any other cover whose address carries access is not carried.
    init(id: String, title: String, subtitle: String? = nil, duration: Double? = nil,
         coverURL: String? = nil, source: String? = nil) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.duration = duration.flatMap { Self.isSeconds($0) ? $0 : nil }
        self.coverURL = coverURL.map(ServerPicturePath.withoutAccess).flatMap { PodcastFeedAddress.carriesAccess($0) ? nil : $0 }
        self.source = source ?? SyncCarried.source(of: id)
    }

    /// Reads through the initializer above, so a kept row meets its rules.
    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(id: try values.decode(String.self, forKey: .id), title: try values.decode(String.self, forKey: .title),
                  subtitle: try values.decodeIfPresent(String.self, forKey: .subtitle),
                  duration: try values.decodeIfPresent(Double.self, forKey: .duration),
                  coverURL: try values.decodeIfPresent(String.self, forKey: .coverURL),
                  source: try values.decode(String.self, forKey: .source))
    }

    /// Whether a value is a duration the rows can store: finite, not negative.
    static func isSeconds(_ value: Double) -> Bool { value.isFinite && value >= 0 }
}

/// Why an entry cannot be played on THIS device. A reason, never silence:
/// resolvability is a property of the device, the entry stays.
nonisolated enum UnavailableReason: Equatable, Sendable {
    /// The source is not set up here (no server of that kind).
    case sourceNotConfigured(source: String)
    /// The server is set up, but this title is not in its library here.
    case notInLibrary
    /// A local file that never lay on this device.
    case fileNotOnDevice
    /// A podcast episode of a show this device does not follow.
    case showNotFollowed
    /// A namespace nobody knows.
    case unknownSource
    /// A routine's rule: a list entry, no title. The routine's start turns
    /// it into episodes.
    case routineRule
}

/// The answer of the seam for one id on this device.
nonisolated enum ItemResolution {
    case playable(LibraryItem)
    case unavailable(UnavailableReason)

    var item: LibraryItem? { if case .playable(let item) = self { return item } else { return nil } }
    var reason: UnavailableReason? { if case .unavailable(let reason) = self { return reason } else { return nil } }
}

/// THE seam for sync behaviour per source (Rule 2: every source, one
/// place). Two questions, answered here and nowhere else:
///
/// 1. `snapshot`: what does an item of this source carry when it travels?
/// 2. `resolve`: what does another device make of an id plus its carried
///    snapshot, with what it knows locally and which sources it has?
///
/// Pure over what the session hands in (the locally known item, whether
/// the source is set up), so the rules are witnessed per source without a
/// provider. `AppSession` wires the knowledge in.
nonisolated enum SyncCarried {
    static let catalogPrefixes = FreeCatalog.allPrefixes

    /// The namespace, or `library` for a bare server audiobook id.
    static func source(of itemId: String) -> String {
        ItemNamespace.of(itemId) ?? "library"
    }

    static func isCatalog(_ itemId: String) -> Bool {
        catalogPrefixes.contains(where: itemId.hasPrefix)
    }

    /// A public cover address may travel; a server's own stays home.
    static func coverMayTravel(_ itemId: String) -> Bool {
        isCatalog(itemId) || ItemNamespace.isRadio(itemId) || ItemNamespace.isRSS(itemId)
    }

    /// Whether the picture of a feed stays on this device: the feed is
    /// private (`premium`), its paid state cannot be read now (nil), the
    /// picture's address carries access, or one of the person's servers
    /// serves it, whose address says where that server stands.
    static func coverStaysHome(cover: String, premium: Bool?) -> Bool {
        (premium ?? true) || PodcastFeedAddress.carriesAccess(cover)
            || ServerPicturePath.holds(cover)
    }

    /// The snapshot of a locally known item. Nil when the item does not
    /// name itself (a stub, the unknown-title placeholder): a placeholder
    /// written into synced data would poison every device's rows.
    /// `premium` is the paid state of a podcast episode's feed: a private
    /// feed's picture stays home (`coverStaysHome`), and so does the
    /// picture of an episode whose feed is not known here, since a picture
    /// that travelled stays on the other devices.
    static func snapshot(forId itemId: String, known: LibraryItem?, coverURL: URL?,
                         premium: Bool? = nil) -> CarriedItem? {
        guard let known, let title = usableTitle(known.media?.metadata?.title, for: itemId) else { return nil }
        let cover = coverURL?.absoluteString
        let travels = coverMayTravel(itemId)
            && !(ItemNamespace.isRSS(itemId) && cover.map { coverStaysHome(cover: $0, premium: premium) } == true)
        return CarriedItem(id: itemId, title: title, subtitle: known.author,
                           duration: known.media?.duration,
                           coverURL: travels ? cover : nil)
    }

    /// A title is only worth carrying when it NAMES the entry: never the
    /// raw id, never the unknown or untitled placeholder in any language
    /// (each device names an untitled catalogue title in its own).
    static func usableTitle(_ candidate: String?, for itemId: String) -> String? {
        guard let text = candidate?.trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty, text != itemId else { return nil }
        let placeholders: Set<String> = ["Unknown Title", String(localized: "Unknown Title"),
                                         "Untitled", String(localized: "Untitled")]
        guard !placeholders.contains(text) else { return nil }
        return text
    }

    /// What this device makes of an id and its snapshot.
    ///
    /// - A locally known item plays, whatever the source.
    /// - A catalogue id is self-describing: it plays from the id alone; the
    ///   snapshot gives it its name and length until the detail is fetched.
    /// - A music server title is self-describing too, once its server is set
    ///   up here: the id names the server and the song, the player fetches the
    ///   detail when it opens it. The session cache only knows what THIS run
    ///   has listed, so a queued Jellyfin song this run had not seen was
    ///   "not playable": the queue did not draw it and the advance ended.
    ///   A song the server no longer has fails at the open, with its sentence.
    /// - A book server title, a local file or an episode this device does not
    ///   know stays visible with its reason, never silently gone.
    static func resolve(itemId: String, carried: CarriedItem?, known: LibraryItem?,
                        sourceConfigured: Bool) -> ItemResolution {
        if let known { return .playable(known) }
        if resolvesOnDemand(itemId, sourceConfigured: sourceConfigured) {
            return .playable(stub(itemId: itemId, carried: carried))
        }
        guard let namespace = ItemNamespace.of(itemId) else {
            // A bare id is a server audiobook: it needs its server.
            return .unavailable(sourceConfigured ? .notInLibrary : .sourceNotConfigured(source: "library"))
        }
        guard ItemNamespace.isKnown(itemId) else { return .unavailable(.unknownSource) }
        switch namespace {
        case "local:": return .unavailable(.fileNotOnDevice)
        case "rss:", "abspod:": return .unavailable(.showNotFollowed)
        case ItemNamespace.routinePrefix: return .unavailable(.routineRule)
        default:
            return .unavailable(sourceConfigured ? .notInLibrary : .sourceNotConfigured(source: namespace))
        }
    }

    /// Whether an id plays from itself without local stock: a catalogue id
    /// always, an id a music server holds when that server is set up here
    /// (the player fetches its detail on open). The ONE question
    /// the rule and the queue's detail fetch ask.
    static func resolvesOnDemand(_ itemId: String, sourceConfigured: Bool) -> Bool {
        if isCatalog(itemId) { return true }
        return sourceConfigured && MusicSourceRule.owner(itemId) != nil
    }

    /// The item an on-demand id becomes without local stock: named by its
    /// snapshot, resolved on demand when played.
    static func stub(itemId: String, carried: CarriedItem?) -> LibraryItem {
        // A snapshot written before the Gutenberg rules reads readable too.
        guard let carried = carried.map(FreeCatalog.gutenbergReadable) else {
            return LibraryItem(id: itemId, media: nil, addedAt: nil)
        }
        return LibraryItem(
            id: itemId,
            media: LibraryItemMedia(
                metadata: LibraryItemMetadata(title: carried.title, authorName: carried.subtitle,
                                              narratorName: nil, seriesName: nil, genres: nil,
                                              publishedYear: nil, description: nil),
                duration: carried.duration, chapters: nil, tracks: nil),
            addedAt: nil)
    }
}
