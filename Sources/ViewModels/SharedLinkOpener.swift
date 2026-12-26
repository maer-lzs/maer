// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import OSLog

/// What a link on maer.fm opens in the app. The link opens only what
/// `SharedLink.opens` confirms from what the link carries, so a link built by
/// hand around an address with access opens nothing, and what this device
/// keeps at home changes nothing. The ways to the content are seams: whether an episode is known,
/// reading a feed nobody follows, resolving a catalog title. A link shows its
/// content and never starts playback.
struct SharedLinkOpener {
    /// What the app opens for a link.
    enum Outcome: Equatable {
        case episode(itemId: String)
        case show(feedURL: String)
        case station(RadioStation)
        case book(itemId: String)
        /// A free music track: the page of its release or of the track.
        case track(itemId: String)
        /// Not a link of this form, or one the app does not open; the one
        /// sentence says so, the reason goes to the log.
        case refused(reason: String)
        /// A station the catalog gave no answer for, or one whose source is
        /// switched off in Settings: the station's page opens in that state.
        case stationPage(uuid: String, StationGap)
    }

    /// What reading a feed nobody follows gave.
    nonisolated enum FeedRead: Equatable, Sendable {
        case read
        /// The feed asks for a sign-in (401 or 403).
        case signInNeeded
        case failed
    }

    /// Why the page of a station link opens without its station.
    nonisolated enum StationGap: Hashable, Sendable {
        /// The catalog did not answer: the device is offline or the request
        /// failed. The page asks again on Retry.
        case notLoaded
        /// Radio Browser is switched off in Settings, so the catalog is not
        /// asked. The page says so and offers no Retry.
        case sourceOff
    }

    /// What the page of a station link shows for an answer of the catalog.
    nonisolated enum StationPageState: Hashable, Sendable {
        case station(RadioStation)
        case notLoaded
        case sourceOff
        /// The catalog answered and does not confirm the id.
        case unknown
    }

    /// What the catalog says of a station a link names.
    enum StationLookup: Equatable {
        /// The catalog's own station.
        case found(RadioStation)
        /// The catalog answered and does not know the id.
        case unknown
        /// The catalog did not answer.
        case notLoaded
        /// Radio Browser is switched off, so the catalog is not asked.
        case sourceOff
    }

    /// Whether the app resolves an episode id now.
    var knows: (String) -> Bool
    /// Reads a feed nobody follows and keeps its episodes for the visit,
    /// and says how it went.
    var browse: (String) async -> FeedRead
    /// Resolves a catalog title, a book or a music track; false when it
    /// cannot be found.
    var resolveCatalog: (String) async -> Bool
    /// The catalog's own station for an id a link names, or whether the
    /// catalog does not know it or did not answer. A link names a real
    /// station's id, so the name and the stream come from here, never from
    /// the link: a link built by hand would otherwise put a foreign stream
    /// under a real station, and it would travel with the recent stations
    /// and the choices.
    var resolveStation: (String) async -> StationLookup

    /// The one sentence for every link the app does not open; a link does
    /// not tell whether it named something private.
    static let refusal = String(localized: "This link can't be opened.")

    /// The sentence of a station page while Radio Browser is switched off.
    static let stationSourceOff = String(localized: "Radio Browser is off in Settings, so this station can't be opened.")

    /// The sentence of a link whose feed asks for a sign-in.
    static let signInNeeded = String(localized: "This show asks for a sign-in, so the link can't open it.")

    /// The sentence for an outcome that opens nothing; nil for one that
    /// opens a page.
    static func sentence(for outcome: Outcome) -> String? {
        switch outcome {
        case .refused(let reason) where reason == "signIn": signInNeeded
        case .refused: refusal
        case .episode, .show, .station, .book, .track, .stationPage: nil
        }
    }

    /// The page's state for the catalog's answer about the id a link names.
    /// Only the catalog's station with that very id is the station.
    nonisolated static func pageState(uuid: String, lookup: StationLookup) -> StationPageState {
        switch lookup {
        case .found(let station) where station.id.lowercased() == SharedLink.stationId(uuid: uuid).lowercased():
            .station(station)
        case .found, .unknown:
            .unknown
        case .notLoaded:
            .notLoaded
        case .sourceOff:
            .sourceOff
        }
    }

    /// The catalog's answer about a station id, asked only while Radio
    /// Browser is switched on.
    static func lookUpStation(_ uuid: String,
                              isAllowed: () -> Bool = { ExternalSources.isAllowed(ExternalSources.radioBrowser) },
                              ask: (String) async throws -> RadioStation? = { try await RadioBrowserClient.station(uuid: $0) }) async -> StationLookup {
        guard isAllowed() else { return .sourceOff }
        do {
            return try await ask(uuid).map { .found($0) } ?? .unknown
        } catch {
            // A device without a way out, a failed request or a cancelled
            // one: no answer of the catalog.
            Logger.library.notice("SHAREDLINK station not loaded: \(FailureReason.of(error), privacy: .public)")
            return .notLoaded
        }
    }

    /// Whether a catalog title opens. One this device holds opens; any other
    /// is asked of its catalog only while that source is switched on, so a
    /// link opens no way around the switch.
    static func lookUpTitle(_ itemId: String,
                            holds: (String) -> Bool = {
                                AppSession.shared.libraryItem(forId: $0)?.media != nil
                                    || DownloadManager.shared.downloadedItemIds.contains($0)
                            },
                            isAllowed: (ExternalSource) -> Bool = { ExternalSources.isAllowed($0) },
                            ask: (String) async -> Bool = { await AppSession.shared.resolveItem(forId: $0) != nil }) async -> Bool {
        if holds(itemId) { return true }
        if let source = ExternalSources.catalog(ofItemId: itemId), !isAllowed(source) {
            Logger.library.notice("SHAREDLINK title not asked: \(source.key, privacy: .public) is switched off")
            return false
        }
        return await ask(itemId)
    }

    /// What a link's read of a feed gave: a feed that means sign in says its
    /// sentence, unless this device follows the feed, whose show then opens
    /// as the person's own; every other answer opens the show.
    nonisolated static func feedRead(_ outcome: FeedFetchOutcome, follows: Bool) -> FeedRead {
        switch outcome {
        case .show:
            return .read
        case .status(let status) where StatusMeaning.from(status: status) == .signIn && !follows:
            return .signInNeeded
        case .status, .failed, .accessUnknown, .awaitsConsent, .leadsToHTTP:
            return .failed
        }
    }

    /// The opener of the app: a feed nobody follows is read without any
    /// sign-in of this device, a catalog title is resolved by the session (a
    /// Jamendo track nobody saw this session is asked for there).
    static func live(knows: @escaping (String) -> Bool) -> SharedLinkOpener {
        SharedLinkOpener(
            knows: knows,
            browse: { feedURL in
                guard let address = PodcastFeedAddress.requestURL(feedURL) else { return .failed }
                let outcome = await PodcastSubscriptions.fetchOutcome(feedURL: address, sendsAccess: false)
                if case .show(let show) = outcome { BrowsedEpisodes.shared.remember(show: show) }
                let key = PodcastIdentity.feedKey(feedURL)
                let follows = await MainActor.run {
                    PodcastSubscriptions.shared.shows.contains { PodcastIdentity.feedKey($0.feedURL) == key }
                }
                return feedRead(outcome, follows: follows)
            },
            resolveCatalog: { await lookUpTitle($0) },
            resolveStation: { await lookUpStation($0) })
    }

    /// Opens what the link names through the one navigation point, or hands
    /// the one sentence to `refuse` and writes the reason to the log.
    func open(_ url: URL, through route: (PlayerSourceTarget) -> Void = { PlayerSourceRouter.shared.open($0) },
              refuse: (String) -> Void) async {
        let outcome = await outcome(for: url)
        if case .stationPage(_, let gap) = outcome {
            Logger.library.notice("SHAREDLINK station page gap=\(String(describing: gap), privacy: .public)")
        }
        guard let target = Self.target(of: outcome) else {
            if case .refused(let reason) = outcome {
                Logger.library.notice("SHAREDLINK refused reason=\(reason, privacy: .public)")
            }
            refuse(Self.sentence(for: outcome) ?? Self.refusal)
            return
        }
        route(target)
    }

    /// The page an outcome opens; nil for a refusal. A music track opens by
    /// the catalog's own rule: a song its release, a Jamendo track its page.
    static func target(of outcome: Outcome) -> PlayerSourceTarget? {
        switch outcome {
        case .episode(let itemId): .podcastEpisode(itemId: itemId)
        case .show(let feedURL): .podcastShow(feedURL: feedURL)
        case .station(let station): .radioStation(station)
        case .book(let itemId): .catalogBook(itemId: itemId)
        case .track(let itemId): PlayerSourceTargets.catalogPage(itemId, markedForm: nil)
        case .stationPage(let uuid, let gap): .radioStationLink(uuid: uuid, gap)
        case .refused: nil
        }
    }

    func outcome(for url: URL) async -> Outcome {
        guard let content = SharedLink.read(url) else { return .refused(reason: "form") }
        // Only what the link carries decides, never what this device knows
        // of the feed: a link opens on every device alike.
        guard SharedLink.opens(content) else { return .refused(reason: "notShared") }
        switch content {
        case .episode(let feedURL, let guid, _):
            let itemId = SharedLink.episodeId(feedURL: feedURL, guid: guid)
            if knows(itemId) { return .episode(itemId: itemId) }
            // A feed nobody follows: read it, then the episode resolves. An
            // episode that left the feed opens its show; a feed that asks
            // for a sign-in says so.
            switch await browse(feedURL) {
            case .read:
                return knows(itemId) ? .episode(itemId: itemId) : .show(feedURL: feedURL)
            case .signInNeeded:
                return .refused(reason: "signIn")
            case .failed:
                return .show(feedURL: feedURL)
            }
        case .show(let feedURL, _):
            return .show(feedURL: feedURL)
        case .station(let uuid, _):
            // The link's own name and stream are for the page on maer.fm;
            // the app takes the station as the catalog has it.
            switch Self.pageState(uuid: uuid, lookup: await resolveStation(uuid)) {
            case .station(let station):
                return .station(station)
            case .unknown:
                return .refused(reason: "stationUnknown")
            case .notLoaded:
                return .stationPage(uuid: uuid, .notLoaded)
            case .sourceOff:
                return .stationPage(uuid: uuid, .sourceOff)
            }
        case .book(let itemId, _):
            return await resolveCatalog(itemId) ? .book(itemId: itemId) : .refused(reason: "bookUnknown")
        case .track(let itemId, _):
            return await resolveCatalog(itemId) ? .track(itemId: itemId) : .refused(reason: "trackUnknown")
        }
    }
}
