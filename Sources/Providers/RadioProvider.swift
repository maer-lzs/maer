// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import OSLog

/// Internet radio as an AudioProvider. Namespace `radio:`. Sources: the
/// open Radio Browser catalog (search) + user-entered stream URLs (managed on
/// the radio source page). Capability flags are HONEST: live audio has no
/// seek, no duration, no progress, no download, no chapters. So none of the
/// capabilities apply and the player switches to its live abstraction.
/// Core stays Foundation-only (MaerCore rule).
@MainActor
final class RadioProvider: AudioProvider {
    static let shared = RadioProvider()
    /// Where the stations the person keeps lie: the settings a witness
    /// handed in, else the app's, asked at every read.
    private let given: UserDefaults?
    private var defaults: UserDefaults { given ?? AppStorageKeys.store }
    /// The measured listening time per station, asked at every play.
    private let listened: @MainActor () -> [String: Int]
    init(defaults: UserDefaults? = nil,
         listened: @escaping @MainActor () -> [String: Int] = { ListeningStatsStore.shared.radioSeconds() }) {
        given = defaults
        self.listened = listened
    }

    var providerId: String { "radio" }
    var mediaTypes: Set<MediaType> { [.radio] }
    var keepsMarksOnDevice: Bool { true }
    func serverPlace(itemId: String) -> ServerPlace { .notKept }
    var capabilities: ProviderCapabilities { [.remoteSearch] }
    var streamAuthHeaders: [String: String] { [:] }
    /// Whether the station's sign-in can be read now, never the sign-in
    /// itself: without an address nobody can say where it would travel.
    func streamAuthHeaders(forItemId itemId: String) -> [String: String]? {
        guard let station = signedInStation(itemId), let url = URL(string: station.streamURL) else { return [:] }
        return StationAccess.headers(for: station, to: url) == nil ? nil : [:]
    }

    func streamAuthHeaders(forItemId itemId: String, to url: URL) -> [String: String]? {
        signedInStation(itemId).map { StationAccess.headers(for: $0, to: url) } ?? [:]
    }

    /// Only a station entered by hand can have a sign-in.
    private func signedInStation(_ id: String) -> RadioStation? {
        id.hasPrefix(ItemNamespace.radioManualPrefix) ? RadioStore.station(forId: id, defaults: defaults) : nil
    }

    /// The radio tab appears once the source is switched on (settings). Like
    /// every source toggle it reacts live.
    var isAvailable: Bool { AppStorageKeys.radioActive }

    func fetchLibraries() async throws -> [ABSLibrary] {
        [ABSLibrary(id: "radio", name: String(localized: "Radio"))]
    }

    /// "Library" = favorites + manual stations (the catalog is search-only).
    func fetchLibraryItems(libraryId: String) async throws -> [LibraryItem] {
        (RadioStore.favorites(defaults: defaults) + RadioStore.manualStations(defaults: defaults)).map(Self.libraryItem(for:))
    }

    /// The last-heard ring and the play-frequency count ("Most Played").
    ///
    /// This is deliberately NOT in `fetchItemDetail`: resolving an item is not
    /// listening to it. The same resolution serves the bounded server check, the
    /// sync refresh and the restore after an app start. A station kept as the
    /// last item scored a play on every launch, with nothing playing.
    func notePlaybackStarted(itemId: String) {
        guard let station = RadioStore.station(forId: itemId, defaults: defaults) ?? sessionStations[itemId] else { return }
        RadioStore.recordRecentNoting(station, defaults: defaults)
        RadioStore.recordPlay(station, seconds: listened(), defaults: defaults)
        checkStream(of: station)
    }

    /// The address a play of the station takes: the person's choice of
    /// variant, else the best.
    private func playedStream(of station: RadioStation) -> String {
        RadioMapping.effectiveStreamURL(
            for: station, selectedURL: RadioStore.selectedVariantURL(for: station, defaults: defaults))
    }

    /// What actually plays (vs the line of the tap), and the icy-name check
    /// against the tile name (log only), which catches app-side swaps AND
    /// hijacked catalog entries. The check is one more request per play, so
    /// it runs where its log is read: behind the measuring gate (Xcode,
    /// TestFlight), never in the App Store.
    private func checkStream(of station: RadioStation) {
        let streamURL = playedStream(of: station)
        let isVariantChoice = streamURL != station.streamURL
        Logger.library.notice("RADIO play id=\(LogId.of(station.id), privacy: .public) name=\(station.name, privacy: .private) stream=\(LogAddress.of(streamURL), privacy: .public) variant=\(isVariantChoice ? "chosen" : "default", privacy: .public)")
        if MetricReceiver.isOn {
            // The check carries no sign-in: a station that has one would refuse it.
            if !StationAccess.isHeld(station.id) {
                RadioDiagnostics.compareICYName(streamURL: streamURL, expectedName: station.name,
                                                stationID: station.id)
            }
        } else {
            // The gate is closed, or not decided yet on a cold start from
            // Siri or a shortcut: the check does not run, the play does not
            // wait for the gate, and the line says which of the two it was.
            Logger.library.notice("RADIO icy-check skipped gate=\(MetricReceiver.decision.rawValue, privacy: .public) id=\(LogId.of(station.id), privacy: .public)")
        }
    }

    func fetchItemDetail(itemId: String) async throws -> LibraryItemDetail {
        guard let station = RadioStore.station(forId: itemId, defaults: defaults) ?? sessionStations[itemId] else {
            throw URLError(.resourceUnavailable)
        }
        let streamURL = playedStream(of: station)
        // One "track" pointing at the live stream; no duration, no chapters.
        return LibraryItemDetail(
            id: station.id,
            media: LibraryItemMedia(
                metadata: LibraryItemMetadata(
                    title: station.name, authorName: nil, narratorName: nil,
                    seriesName: nil, genres: station.tags.isEmpty ? nil : station.tags,
                    publishedYear: nil, description: nil),
                duration: nil, chapters: nil,
                tracks: [ABSAudioTrack(index: 0, startOffset: 0, duration: nil,
                                       contentUrl: streamURL, metadata: nil)]),
            userMediaProgress: nil)
    }

    /// The station's icon from the catalog, for every surface that asks the
    /// source for a cover. An icon on a Wikimedia host passes their switch
    /// first (`RadioLogoService.mayLoad`).
    func coverURL(forItemId itemId: String) -> URL? {
        station(forId: itemId).flatMap { RadioLogoService.catalogIcon(of: $0) }
    }

    /// Radio content paths ARE absolute stream URLs.
    func streamURL(forContentPath contentPath: String) -> URL? {
        URL(string: contentPath)
    }

    /// Whether the station's server refuses its stream for want of a sign-in.
    func asksForSignIn(itemId: String) async -> Bool {
        guard let station = signedInStation(itemId), let url = URL(string: station.streamURL),
              let headers = StationAccess.headers(for: station, to: url) else { return false }
        var request = URLRequest(url: url, timeoutInterval: 10)
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        do {
            let (bytes, response) = try await HTTP.bytes(for: request)
            bytes.task.cancel()
            return (response as? HTTPURLResponse)?.statusCode == 401
        } catch {
            Logger.library.notice("RADIO sign-in question not answered id=\(LogId.of(itemId), privacy: .public): \(FailureReason.of(error), privacy: .public)")
            return false
        }
    }

    /// No progress for live audio. Empty by design (no capability).
    func fetchAllProgress() async throws -> [String: BookProgress] { [:] }
    func updateProgress(itemId: String, currentTime: Double, duration: Double, isFinished: Bool) async throws {}

    func fetchBookmarks(itemId: String) async throws -> [ABSBookmark] { [] }
    func createBookmark(itemId: String, time: Double, title: String) async throws {}
    func deleteBookmark(itemId: String, time: Double) async throws {}

    // MARK: - Session catalog cache

    /// Stations surfaced by search this session. Keeps catalog hits playable
    /// and resolvable (favorites/manual persist in RadioStore instead).
    private(set) var sessionStations: [String: RadioStation] = [:]

    func remember(_ stations: [RadioStation]) {
        for station in stations { sessionStations[station.id] = station }
    }

    func station(forId id: String) -> RadioStation? {
        RadioStore.station(forId: id, defaults: defaults) ?? sessionStations[id]
    }

    func libraryItem(forId id: String) -> LibraryItem? {
        station(forId: id).map(Self.libraryItem(for:))
    }

    nonisolated static func libraryItem(for station: RadioStation) -> LibraryItem {
        LibraryItem(id: station.id, media: LibraryItemMedia(
            metadata: LibraryItemMetadata(
                title: station.name, authorName: nil, narratorName: nil,
                seriesName: nil, genres: nil, publishedYear: nil, description: nil),
            duration: nil, chapters: nil, tracks: nil), addedAt: 0)
    }

    /// What a search asks of radio now (`RadioSearchRule`): the Radio tab
    /// and the Radio Catalog switch.
    static var searchScope: RadioSearchRule.Scope {
        RadioSearchRule.scope(tabOn: AppStorageKeys.radioTabEnabledValue, catalogOn: AppStorageKeys.radioActive)
    }

    /// Station search. Favorites and stations entered by hand filter
    /// locally, always; Radio Browser is asked only in `.withCatalog` and
    /// online. A failed catalog search is not "no stations": with no local
    /// hit it throws, so the search counts the source as failed; beside
    /// local hits it is logged and the local hits stand.
    func searchStations(query: String, scope: RadioSearchRule.Scope) async throws -> [RadioStation] {
        guard scope != .off else { return [] }
        let local = (RadioStore.favorites(defaults: defaults) + RadioStore.manualStations(defaults: defaults))
            .filter { $0.name.localizedCaseInsensitiveContains(query) }
        guard scope == .withCatalog, await Reachability.isConnected() else { return local }
        let answer = await FetchAnswer.of("radio search", logger: .library) {
            try await RadioBrowserClient.search(name: query)
        }
        if answer.failed, !local.isEmpty { return local }
        let remote = try answer.get()
        remember(remote)
        var seen = Set(local.map(\.id))
        return local + remote.filter { seen.insert($0.id).inserted }
    }
}

extension RadioProvider: SearchableProvider {
    @MainActor
    func search(query: String) async throws -> [SearchResult] {
        #if DEBUG
        if UITestSeed.isActive {
            return UITestSeed.seedRadioStations
                .filter { $0.name.localizedCaseInsensitiveContains(query) }
                .map { SearchResult(id: $0.id, kind: .radioStation, title: $0.name) }
        }
        #endif
        return try await searchStations(query: query, scope: Self.searchScope).map { station in
            SearchResult(id: station.id, kind: .radioStation, title: station.name,
                         subtitle: station.tags.first,
                         coverURL: RadioLogoService.catalogIcon(of: station))
        }
    }
}
