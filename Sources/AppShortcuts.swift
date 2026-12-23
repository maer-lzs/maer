// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import AppIntents
import CoreSpotlight
import Foundation
import MediaIntents
import MediaPlayer
import OSLog
import Synchronization

/// "Continue listening": opens the app and resumes the last played book. The
/// same path as the home-screen quick action (pending flag + notification,
/// carried out by the library).
struct ContinueListeningIntent: AppIntent {
    static let title: LocalizedStringResource = "Continue Listening"
    static let description = IntentDescription("Resumes the last played audiobook.")
    /// Most robust variant: bring the app to the foreground and start there
    /// (starting audio from the background would be more error-prone).
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        // What can be known before the app opens is said, not called a
        // success: a device without a last played title and without an
        // open player has nothing to continue.
        if AppSession.shared.playerCoordinator.findsNothingToContinue {
            Logger.library.notice("SIRI continue: nothing to continue on this device")
            throw ResumeAsk.Refusal(ResumeTarget.Missing.noLastPlayed.sentence)
        }
        ResumeRequest.askContinue()
        NotificationCenter.default.post(name: .resumeLastBookRequested, object: nil)
        return .result()
    }
}

// MARK: - "Play [book]"

/// Book entity for the Siri parameter. Fed from the library rows, which
/// hold the library since the document was poured into them; the document
/// in Documents stays the reader of last resort for a device that has not
/// migrated yet.
///
/// Its `id` is the outward id (`OutwardItemRef`); the library id stays in
/// the app and is what a request starts.
struct BookEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Audiobook"
    static let defaultQuery = BookQuery()

    let id: String
    let itemId: String
    let title: String
    let author: String?
    var narrator: String? = nil
    var series: String? = nil
    var genres: [String] = []

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(
            title: "\(title)",
            subtitle: author.map { "\($0)" }
        )
    }
}

/// The same book for the audio domain of iOS 27 (`.audio.audiobook`): what
/// Siri and the system's search ask about a book. It comes from the one
/// reading of the rows (`BookQuery`); a field the library does not hold
/// stays empty.
@available(iOS 27, *)
@AppEntity(schema: .audio.audiobook)
struct AudiobookEntity: AppEntity {
    static let defaultQuery = AudiobookQuery()

    let id: String
    let itemId: String
    var title: String?
    var author: String?
    var genre: String?
    var narrator: String?
    var publisher: String?
    var purchaseDate: Date?
    var releaseDate: Date?
    var seriesTitle: String?

    init(_ book: BookEntity) {
        id = book.id
        itemId = book.itemId
        title = book.title
        author = book.author
        genre = book.genres.isEmpty ? nil : book.genres.joined(separator: ", ")
        narrator = book.narrator
        seriesTitle = book.series
    }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(title ?? "")", subtitle: author.map { "\($0)" })
    }
}

@available(iOS 27, *)
struct AudiobookQuery: EntityStringQuery {
    // The book query, in the form of the audio domain.
    func entities(for identifiers: [String]) async throws -> [AudiobookEntity] {
        try await BookQuery().entities(for: identifiers).map(AudiobookEntity.init)
    }

    func entities(matching string: String) async throws -> [AudiobookEntity] {
        try await BookQuery().entities(matching: string).map(AudiobookEntity.init)
    }

    func suggestedEntities() async throws -> [AudiobookEntity] {
        try await BookQuery().suggestedEntities().map(AudiobookEntity.init)
    }
}

/// Where the book query reads: the rows of this device and its tags. A
/// witness binds one of its own to its task (`own`).
nonisolated struct BookStock: Sendable {
    var rows: @Sendable () async throws -> LibraryRowStore? = { try await MaerDatabase.libraryRows() }
    var tags: @Sendable () -> ((String) -> String?)? = { OutwardServerTag.appTagOf() }

    /// The stock of one task and every task it starts; nil in the app.
    @TaskLocal static var own: BookStock?
}

struct BookQuery: EntityStringQuery {
    /// The items the rows hold; no rows or a failed read is no item.
    nonisolated static func items(rows: LibraryRowStore?) async -> [LibraryItem] {
        await read(rows: rows) ?? []
    }

    /// What a reading of the rows says: no stock yet is no reading, an empty
    /// stock is an empty library. Pure.
    nonisolated static func readItems(_ loaded: [LibraryItem]?) -> [LibraryItem]? {
        loaded
    }

    /// The items the rows hold, or nil when there are no rows or they did
    /// not read: a failure is no empty library.
    nonisolated static func read(rows: LibraryRowStore?) async -> [LibraryItem]? {
        guard let rows else { return nil }
        let key = await rows.readKey()
        if let kept = memo.withLock({ $0 }), memoHolds(cached: kept.key, now: key) { return kept.items }
        do {
            guard let items = readItems(try await rows.loadAll()?.items) else { return nil }
            loads.withLock { $0[key.connection, default: 0] += 1 }
            memo.withLock { $0 = (key, items) }
            return items
        } catch {
            Logger.library.error("SHORTCUT rows failed reason=\(String(describing: error), privacy: .public)")
            return nil
        }
    }

    /// The items of the last read with the key they were read under: every
    /// query of Siri and the search asks the rows, and a large library
    /// takes longer to read than a query may take.
    private static let memo = Mutex<(key: LibraryRowStore.ReadKey, items: [LibraryItem])?>(nil)
    /// How often the rows of a connection were read from the disk.
    private static let loads = Mutex<[ObjectIdentifier: Int]>([:])

    /// Whether a kept reading still holds: the same connection, nothing
    /// written since. Pure.
    nonisolated static func memoHolds(cached: LibraryRowStore.ReadKey?, now: LibraryRowStore.ReadKey) -> Bool {
        cached == now
    }

    /// How often the rows behind `rows` were read from the disk.
    nonisolated static func diskReads(of rows: LibraryRowStore) async -> Int {
        let key = await rows.readKey()
        return loads.withLock { $0[key.connection] ?? 0 }
    }

    /// The books the rows hold, each with its outward id.
    nonisolated static func books(rows: LibraryRowStore?, tagOf: (String) -> String?) async -> [BookEntity] {
        books(from: await items(rows: rows), tagOf: tagOf)
    }

    /// The entity of one item under `id`; an item without a title is no book.
    nonisolated static func book(_ item: LibraryItem, id: String) -> BookEntity? {
        guard let metadata = item.media?.metadata, let title = metadata.title else { return nil }
        return BookEntity(id: id, itemId: item.id, title: title, author: item.author,
                          narrator: metadata.narratorName, series: metadata.seriesName, genres: metadata.genres ?? [])
    }

    /// The entities on offer: a book needs a title and an outward id, so a
    /// book whose server the register does not name stays out.
    nonisolated static func books(from items: [LibraryItem], tagOf: (String) -> String?) -> [BookEntity] {
        items.compactMap { item in
            OutwardItemRef.ref(itemId: item.id, serverTag: tagOf(item.id)).flatMap { book(item, id: $0) }
        }
    }

    /// The books the identifiers name, in their order. An outward id finds
    /// its book when this device knows its owner. An identifier that is no
    /// outward id is a library id from an older shortcut and finds its book
    /// in the rows, without the register and without the salt; it carries
    /// its outward id when there is one, else its own.
    nonisolated static func books(for identifiers: [String], in items: [LibraryItem],
                                  tagOf: (String) -> String?) -> [BookEntity] {
        identifiers.compactMap { identifier in
            guard OutwardItemRef.parts(of: identifier) != nil else {
                return items.first { $0.id == identifier }.flatMap { item in
                    book(item, id: OutwardItemRef.ref(itemId: item.id, serverTag: tagOf(item.id)) ?? identifier)
                }
            }
            guard let itemId = OutwardItemRef.itemId(ref: identifier, tagOf: tagOf),
                  let item = items.first(where: { $0.id == itemId }),
                  let ref = OutwardItemRef.ref(itemId: itemId, serverTag: tagOf(itemId)) else { return nil }
            return book(item, id: ref)
        }
    }

    /// The rows' items and the tags of this device; without a salt or a
    /// register no item has a tag. Both entities of a book ask this reading;
    /// `rowsRead` and `tagsKnown` say whether it knows the library.
    nonisolated static func current() async -> (items: [LibraryItem], tagOf: (String) -> String?,
                                                rowsRead: Bool, tagsKnown: Bool) {
        let stock = BookStock.own ?? BookStock()
        let tags = stock.tags()
        var rows: LibraryRowStore?
        do {
            rows = try await stock.rows()
        } catch {
            Logger.library.error("SHORTCUT rows unavailable reason=\(String(describing: error), privacy: .public)")
        }
        let items = await Self.read(rows: rows)
        return (items ?? [], tags ?? { _ in nil }, items != nil, tags != nil)
    }

    func entities(for identifiers: [String]) async throws -> [BookEntity] {
        let now = await Self.current()
        return Self.books(for: identifiers, in: now.items, tagOf: now.tagOf)
    }

    /// How many books a shortcut and Siri suggest.
    nonisolated static let suggestionLimit = 12

    /// The books a typed search finds: the one search for books, the one
    /// Siri's play asks too (`AudioAsk`), over title and author, without
    /// case or accents.
    nonisolated static func matching(_ text: String, in books: [BookEntity]) -> [BookEntity] {
        AudioAsk.books(for: .search(text), in: books, lastPlayedId: nil)
    }

    /// What a shortcut and Siri suggest of any kind: the first entries, at
    /// most `suggestionLimit`.
    nonisolated static func suggested<Item>(in items: [Item]) -> [Item] {
        Array(items.prefix(suggestionLimit))
    }

    func entities(matching string: String) async throws -> [BookEntity] {
        let now = await Self.current()
        return Self.matching(string, in: Self.books(from: now.items, tagOf: now.tagOf))
    }

    func suggestedEntities() async throws -> [BookEntity] {
        let now = await Self.current()
        return Self.suggested(in: Self.books(from: now.items, tagOf: now.tagOf))
    }
}

// MARK: - Siri's "play" in the audio domain (iOS 27)

/// What Siri asks for when it asks this app to play: nothing named (the
/// person said only "play something"), a search, or what the app does not
/// answer (an address).
/// The entities a query hands back for the identifiers it is asked: the one
/// pick of every query whose entities carry their id. Pure.
nonisolated enum EntityPick {
    /// The items the identifiers name, in the order of the identifiers; an
    /// identifier that names none is left out, and of two items with one id
    /// the first answers, as the search over the list did.
    static func picked<Item>(_ identifiers: [String], from items: [Item], id: (Item) -> String) -> [Item] {
        var byId: [String: Item] = [:]
        for item in items where byId[id(item)] == nil { byId[id(item)] = item }
        return identifiers.compactMap { byId[$0] }
    }
}

nonisolated enum AudioAsk: Equatable, Sendable {
    case unnamed
    case search(String)
    case unanswered

    /// The kind of the ask for a log line; never the words of a search.
    var kind: String {
        switch self {
        case .unnamed: "unnamed"
        case .search: "search"
        case .unanswered: "unanswered"
        }
    }

    /// What an ask finds among `titles`, for every kind: nothing named is
    /// continue listening, the last played title when it is on offer; a
    /// search finds the titles one of whose `fields` contains it, without
    /// case or accents.
    static func found<Title>(for ask: AudioAsk, in titles: [Title], itemId: (Title) -> String,
                             fields: (Title) -> [String?], lastPlayedId: String?) -> [Title] {
        switch ask {
        case .unnamed:
            return titles.filter { itemId($0) == lastPlayedId }
        case .search(let text):
            let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !query.isEmpty else { return [] }
            let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
            return titles.filter { title in
                fields(title).contains { $0?.range(of: query, options: options) != nil }
            }
        case .unanswered:
            return []
        }
    }

    /// The books an ask finds, by title and author.
    static func books(for ask: AudioAsk, in books: [BookEntity], lastPlayedId: String?) -> [BookEntity] {
        found(for: ask, in: books, itemId: \.itemId, fields: { [$0.title, $0.author] }, lastPlayedId: lastPlayedId)
    }

    /// The stations an ask finds, by name.
    static func stations(for ask: AudioAsk, in stations: [RadioStation], lastPlayedId: String?) -> [RadioStation] {
        found(for: ask, in: stations, itemId: \.id, fields: { [$0.name] }, lastPlayedId: lastPlayedId)
    }

    /// The lists an ask finds, by name. Nothing named continues a title,
    /// never a list: what played last is a title.
    static func lists(for ask: AudioAsk, in lists: [MaerPlaylists.Playlist]) -> [MaerPlaylists.Playlist] {
        found(for: ask, in: lists, itemId: \.id, fields: { [$0.name] }, lastPlayedId: nil)
    }

    /// The episodes an ask finds, by title and the show's title.
    static func episodes(for ask: AudioAsk, in episodes: [EpisodeOffer], lastPlayedId: String?) -> [EpisodeOffer] {
        found(for: ask, in: episodes, itemId: \.itemId, fields: { [$0.title, $0.showTitle] }, lastPlayedId: lastPlayedId)
    }
}

/// An episode on offer to Siri, with its show: the episodes of the shows
/// subscribed by their feed (`rss:` ids). An episode without a GUID is named
/// by its enclosure address, which can carry access, so the id that leaves
/// is `outwardId`, and a show named by its feed address leaves under its
/// host (`OutwardShowTitle`). An Audiobookshelf episode is not offered yet: the owner
/// register names only library ids, so its server has no tag.
nonisolated struct EpisodeOffer: Equatable, Sendable {
    let itemId: String
    let title: String
    let showId: String
    let showTitle: String
    let released: Date?
    let duration: Double?

    /// Whether an episode is on offer: one with a feed's id.
    static func isOffered(_ episode: PodcastEpisode) -> Bool { ItemNamespace.of(episode.guid) == "rss:" }

    /// Whether a show has an episode on offer.
    static func hasOffer(_ show: PodcastShow) -> Bool { show.episodes.contains(where: isOffered) }

    /// The episodes of a show on offer, newest first: the one order of
    /// what Siri starts and what it is offered.
    static func offeredNewestFirst(_ show: PodcastShow) -> [PodcastEpisode] {
        show.episodes.filter(isOffered).sorted { $0.pubDate > $1.pubDate }
    }

    /// What Siri starts for a whole show: the episode on offer that is
    /// begun (the newest begun, when there are several), else the newest
    /// one not heard; nil when every one is heard.
    static func showStart(_ show: PodcastShow, state: (PodcastEpisode) -> EpisodePlayState) -> String? {
        let offered = offeredNewestFirst(show)
        if let begun = offered.first(where: { if case .inProgress = state($0) { true } else { false } }) {
            return begun.guid
        }
        return offered.first { if case .played = state($0) { false } else { true } }?.guid
    }

    /// What Siri gets for an ask: the episodes it finds, the newest first,
    /// at most `limit`. Every episode of every show is asked; only the answer
    /// is bounded, so it stays a handful of entities however long the
    /// shows' histories are.
    static func answer(for ask: AudioAsk, in shows: [PodcastShow], lastPlayedId: String?, limit: Int) -> [EpisodeOffer] {
        let found = AudioAsk.episodes(for: ask, in: episodes(from: shows), lastPlayedId: lastPlayedId)
        return Array(found.sorted { ($0.released ?? .distantPast) > ($1.released ?? .distantPast) }.prefix(limit))
    }

    /// The episodes of `shows` that are on offer, newest first per show.
    static func episodes(from shows: [PodcastShow]) -> [EpisodeOffer] {
        shows.flatMap { show in
            // The title belongs to the show: worked out once for its episodes.
            let showTitle = OutwardShowTitle.of(title: show.title, feedURL: show.feedURL)
            return offeredNewestFirst(show)
                .map { episode in
                    EpisodeOffer(itemId: episode.guid, title: episode.title, showId: show.id,
                                 showTitle: showTitle,
                                 released: episode.pubDate > 0 ? Date(timeIntervalSince1970: episode.pubDate / 1000) : nil,
                                 duration: episode.duration > 0 ? episode.duration : nil)
                }
        }
    }

    /// The id this episode leaves the app with (`OutwardEpisodeId`).
    var outwardId: String { OutwardEpisodeId.of(itemId) }

    /// The episodes `identifiers` name, in their order: by the id that
    /// leaves, or by an id of the app a shortcut saved before still holds.
    static func offers(for identifiers: [String], in shows: [PodcastShow]) -> [EpisodeOffer] {
        let wanted = Set(identifiers)
        let found = episodes(from: shows).filter { wanted.contains($0.itemId) || wanted.contains($0.outwardId) }
        return identifiers.compactMap { id in found.first { OutwardEpisodeId.names(id, guid: $0.itemId) } }
    }

    /// The id of the app an id from outside names; an id that names no
    /// episode on offer stays as it came.
    static func inner(of id: String, in shows: [PodcastShow]) -> String {
        offers(for: [id], in: shows).first?.itemId ?? id
    }
}

/// A show for the audio domain (`.audio.podcastShow`), from the shows
/// subscribed by their feed; its id is the show's id in the app.
@available(iOS 27, *)
@AppEntity(schema: .audio.podcastShow)
struct PodcastShowEntity: AppEntity {
    static let defaultQuery = PodcastShowQuery()

    let id: String
    var title: String
    var showDescription: String?

    init(id: String, title: String) {
        self.id = id
        self.title = title
    }

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(title)") }
}

@available(iOS 27, *)
struct PodcastShowQuery: EntityStringQuery {
    /// The shows on offer: those with an episode on offer.
    @MainActor
    static func shows() -> [PodcastShowEntity] {
        offer(SiriDoors.current.shows())
    }

    /// The shows on offer among `shows`, as entities.
    @MainActor
    static func offer(_ shows: [PodcastShow]) -> [PodcastShowEntity] {
        shows.filter(EpisodeOffer.hasOffer).map { PodcastShowEntity(id: $0.id, title: OutwardShowTitle.of(title: $0.title, feedURL: $0.feedURL)) }
    }

    func entities(for identifiers: [String]) async throws -> [PodcastShowEntity] {
        EntityPick.picked(identifiers, from: await Self.shows(), id: \.id)
    }

    func entities(matching string: String) async throws -> [PodcastShowEntity] {
        let shows = await Self.shows()
        return AudioAsk.found(for: .search(string), in: shows, itemId: \.id, fields: { [$0.title] }, lastPlayedId: nil)
    }

    func suggestedEntities() async throws -> [PodcastShowEntity] {
        BookQuery.suggested(in: await Self.shows())
    }
}

/// An episode for the audio domain (`.audio.podcastEpisode`), with its show.
@available(iOS 27, *)
@AppEntity(schema: .audio.podcastEpisode)
struct PodcastEpisodeEntity: AppEntity {
    static let defaultQuery = PodcastEpisodeQuery()

    let id: String
    var title: String
    var show: PodcastShowEntity?
    var showName: String?
    var releaseDate: Date?
    var duration: Double?

    init(_ offer: EpisodeOffer) {
        id = offer.outwardId
        title = offer.title
        show = PodcastShowEntity(id: offer.showId, title: offer.showTitle)
        showName = offer.showTitle
        releaseDate = offer.released
        duration = offer.duration
    }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(title)", subtitle: showName.map { "\($0)" })
    }
}

@available(iOS 27, *)
struct PodcastEpisodeQuery: EntityStringQuery {
    /// The shows as the podcast surface holds them; the one read on the
    /// main actor, a copy of values.
    @MainActor
    static func shows() -> [PodcastShow] { SiriDoors.current.shows() }

    /// Works `work` out off the main actor: every episode of every show can
    /// be a hundred thousand rows for long histories, too much for the
    /// actor that draws the screen.
    nonisolated static func offMain<Result: Sendable>(_ work: @escaping @Sendable ([PodcastShow]) -> Result) async -> Result {
        let shows = await shows()
        // detached because a nonisolated async function runs on its caller's
        // executor, and the caller of an entity query is the main actor.
        return await Task.detached(priority: .userInitiated) { work(shows) }.value
    }

    /// The answer to an ask, off the main actor.
    nonisolated static func answer(for ask: AudioAsk, lastPlayedId: String?) async -> [EpisodeOffer] {
        await offMain { EpisodeOffer.answer(for: ask, in: $0, lastPlayedId: lastPlayedId, limit: BookQuery.suggestionLimit) }
    }

    func entities(for identifiers: [String]) async throws -> [PodcastEpisodeEntity] {
        await Self.offMain { EpisodeOffer.offers(for: identifiers, in: $0) }.map(PodcastEpisodeEntity.init)
    }

    func entities(matching string: String) async throws -> [PodcastEpisodeEntity] {
        await Self.answer(for: .search(string), lastPlayedId: nil).map(PodcastEpisodeEntity.init)
    }

    func suggestedEntities() async throws -> [PodcastEpisodeEntity] {
        let newest = await Self.offMain { shows in
            BookQuery.suggested(in: EpisodeOffer.episodes(from: shows)
                .sorted { ($0.released ?? .distantPast) > ($1.released ?? .distantPast) })
        }
        return newest.map(PodcastEpisodeEntity.init)
    }
}

/// A live station for the audio domain (`.audio.liveRadioStation`): one the
/// person keeps (`RadioStore.onHand`), with the id of the app, which carries
/// no address. A catalog station heard only in this session is not offered:
/// it resolves by id only until the app ends.
@available(iOS 27, *)
@AppEntity(schema: .audio.liveRadioStation)
struct RadioStationEntity: AppEntity {
    static let defaultQuery = RadioStationQuery()

    let id: String
    var title: String
    /// Who broadcasts the station; the stored station names none.
    var providerName: String?

    init(_ station: RadioStation) {
        id = station.id
        title = station.name
    }

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(title)") }
}

@available(iOS 27, *)
struct RadioStationQuery: EntityStringQuery {
    @MainActor
    static func stations() -> [RadioStation] { SiriDoors.current.stations() }

    func entities(for identifiers: [String]) async throws -> [RadioStationEntity] {
        EntityPick.picked(identifiers, from: await Self.stations(), id: \.id).map(RadioStationEntity.init)
    }

    func entities(matching string: String) async throws -> [RadioStationEntity] {
        AudioAsk.stations(for: .search(string), in: await Self.stations(), lastPlayedId: nil).map(RadioStationEntity.init)
    }

    func suggestedEntities() async throws -> [RadioStationEntity] {
        BookQuery.suggested(in: await Self.stations()).map(RadioStationEntity.init)
    }
}

/// A list of this device for the audio domain (`.audio.playlist`), the
/// routines among them; its id is the list's, which carries no address. The
/// playlists of a music server are not offered.
@available(iOS 27, *)
@AppEntity(schema: .audio.playlist)
struct PlaylistEntity: AppEntity {
    static let defaultQuery = PlaylistQuery()

    let id: String
    var title: String
    /// A list of this device is the person's own: made by them, not put
    /// together for them, with no other owner to name.
    var createdByMe: Bool?
    var curatedForMe: Bool?
    var owner: PlaylistOwner?

    init(_ list: MaerPlaylists.Playlist) {
        id = list.id
        title = list.name
        createdByMe = true
        curatedForMe = false
    }

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(title)") }
}

/// Who a list belongs to, in the form the schema asks; a list of this
/// device names none.
@available(iOS 27, *)
@UnionValue
enum PlaylistOwner {
    case person(IntentPerson)
    case name(String)
}

@available(iOS 27, *)
struct PlaylistQuery: EntityStringQuery {
    /// The lists of this device, in their order.
    @MainActor
    static func lists() -> MaerPlaylists { SiriDoors.current.lists() }

    func entities(for identifiers: [String]) async throws -> [PlaylistEntity] {
        EntityPick.picked(identifiers, from: await Self.lists().playlists, id: \.id).map(PlaylistEntity.init)
    }

    func entities(matching string: String) async throws -> [PlaylistEntity] {
        AudioAsk.lists(for: .search(string), in: await Self.lists().playlists).map(PlaylistEntity.init)
    }

    func suggestedEntities() async throws -> [PlaylistEntity] {
        BookQuery.suggested(in: await Self.lists().playlists).map(PlaylistEntity.init)
    }
}

/// What Siri's play starts for a kind: a title through the one door of
/// continue listening, or a list through the one start of every list.
nonisolated enum AudioStart: Equatable, Sendable {
    case item(String)
    /// An episode by the id it left the app with (`OutwardEpisodeId`).
    case episode(String)
    case list(String)
    /// A whole show: its begun episode, else its newest unheard one
    /// (`EpisodeOffer.showStart`).
    case show(String)
}

/// The kinds Siri may ask this app to play; each kind joins with its slice.
@available(iOS 27, *)
@UnionValue
enum PlayableAudio {
    case audiobook(AudiobookEntity)
    case episode(PodcastEpisodeEntity)
    case show(PodcastShowEntity)
    case station(RadioStationEntity)
    case playlist(PlaylistEntity)

    /// What the intent starts: a title by its id of the app, a list, or a show.
    var start: AudioStart {
        switch self {
        case .audiobook(let book): .item(book.itemId)
        case .episode(let episode): .episode(episode.id)
        case .show(let show): .show(show.id)
        case .station(let station): .item(station.id)
        case .playlist(let list): .list(list.id)
        }
    }
}

/// What Siri's search reads and Siri's play starts, each the app's own. A
/// witness binds its own to its task (`own`).
@available(iOS 27, *)
struct SiriDoors: Sendable {
    typealias Front = @MainActor () async throws -> Bool

    /// The shows as the podcast surface holds them.
    var shows: @MainActor @Sendable () -> [PodcastShow] = { PodcastShowSources.active() }
    /// The stations the person keeps.
    var stations: @MainActor @Sendable () -> [RadioStation] = { RadioStore.onHand() }
    /// The lists of this device.
    var lists: @MainActor @Sendable () -> MaerPlaylists = { RoutineQuery.lists() }
    var lastPlayedId: @MainActor @Sendable () -> String? = { AppStorageKeys.lastPlayedItemIdValue }
    /// How far an episode is heard.
    var heard: @MainActor @Sendable (PodcastEpisode) -> EpisodePlayState = {
        PodcastProgressStore.shared.state(guid: $0.guid, duration: $0.duration)
    }
    /// The one door of continue listening.
    var resume: @MainActor @Sendable (String, Front) async throws -> Void = { itemId, front in
        try await ResumeListeningIntent.run(itemId: itemId, bringsAppToFront: front)
    }
    /// The one start of every list.
    var startList: @MainActor @Sendable (MaerPlaylists.Playlist, Bool) async -> Bool = { list, shuffled in
        await RoutinePlayback.start(list, in: PlaylistQuery.lists(), on: SiriDoors.coordinator, shuffled: shuffled)
    }
    /// The app's way to say a sentence once it is in front.
    var say: @MainActor @Sendable (String, NoticeCause) -> Void = { sentence, cause in
        SiriDoors.coordinator.sayOpenFailure(sentence, cause: cause, title: nil)
    }
    @MainActor private static var coordinator: PlayerCoordinator { AppSession.shared.playerCoordinator }

    /// The doors of one task and every task it starts; nil in the app.
    @TaskLocal static var own: SiriDoors?
    static var current: SiriDoors { own ?? SiriDoors() }
}

/// Siri's start of a list: the one start of every list
/// (`RoutinePlayback.start`), as the list's Play button, in the background.
/// The app comes to the front only to say that the list is not here or
/// starts nothing.
@available(iOS 27, *)
@MainActor
enum PlaylistStart {
    /// What a request comes to; the sentence the app says for it, if any.
    nonisolated static func sentence(for request: RoutinePlayback.Request, started: Bool) -> String? {
        switch request {
        case .start: started ? nil : String(localized: "This playlist has nothing to play right now.")
        case .wait: String(localized: "This playlist is still being read. Try again in a moment.")
        case .missing: String(localized: "This playlist is not on this device.")
        }
    }

    /// The sign the sentence stands with: a list with nothing to play right
    /// now, or one still being read, is no error and takes the info sign; a
    /// list not on this device keeps the warning.
    nonisolated static func cause(for request: RoutinePlayback.Request, started: Bool) -> NoticeCause {
        switch request {
        case .start, .wait: return .nothingYet
        case .missing: return .unknown
        }
    }

    /// Starts the list `listId` among `store`'s lists. A list the start read
    /// has not reached yet is not here for Siri: there is no view to wait in.
    static func run(listId: String, shuffled: Bool = false, in store: MaerPlaylists,
                    bringsAppToFront: @MainActor () async throws -> Bool) async throws {
        let request = RoutinePlayback.request(listId, in: store.playlists, complete: !store.startIncomplete)
        var started = false
        if case .start(let list) = request { started = await SiriDoors.current.startList(list, shuffled) }
        Logger.library.notice("SIRI list start=\(started) found=\(request != .missing && request != .wait)")
        guard let sentence = sentence(for: request, started: started) else { return }
        guard try await bringsAppToFront() else {
            Logger.library.notice("SIRI list says nothing: the system cannot bring the app to the front")
            return
        }
        SiriDoors.current.say(sentence, cause(for: request, started: started))
    }
}

/// Siri's search for what to play, over the books of this device.
@available(iOS 27, *)
struct PlayableAudioSearch: IntentValueQuery {
    func values(for input: AudioSearch) async throws -> [PlayableAudio] {
        let ask: AudioAsk = switch input.criteria {
        case .unspecified: .unnamed
        case .searchQuery(let text): .search(text)
        case .url: .unanswered
        @unknown default: .unanswered
        }
        return await Self.found(for: ask)
    }

    /// What the ask finds among everything on offer.
    static func found(for ask: AudioAsk) async -> [PlayableAudio] {
        let lastPlayed = await SiriDoors.current.lastPlayedId()
        let now = await BookQuery.current()
        let books = AudioAsk.books(for: ask, in: BookQuery.books(from: now.items, tagOf: now.tagOf), lastPlayedId: lastPlayed)
        let episodes = await PodcastEpisodeQuery.answer(for: ask, lastPlayedId: lastPlayed)
        let stations = AudioAsk.stations(for: ask, in: await RadioStationQuery.stations(), lastPlayedId: lastPlayed)
        let lists = AudioAsk.lists(for: ask, in: await PlaylistQuery.lists().playlists)
        // A show is found by its name; nothing named continues a title, never a show.
        let shows = AudioAsk.found(for: ask, in: await PodcastShowQuery.shows(), itemId: \.id,
                                   fields: { [$0.title] }, lastPlayedId: nil)
        Logger.library.notice("SIRI audio search ask=\(ask.kind, privacy: .public) books=\(books.count) episodes=\(episodes.count) shows=\(shows.count) stations=\(stations.count) lists=\(lists.count)")
        return books.map { .audiobook(AudiobookEntity($0)) } + episodes.map { .episode(PodcastEpisodeEntity($0)) }
            + shows.map { .show($0) }
            + stations.map { .station(RadioStationEntity($0)) } + lists.map { .playlist(PlaylistEntity($0)) }
    }
}

/// How Siri may ask a title to be played; a book plays from where it stands.
@available(iOS 27, *)
@AppEnum(schema: .audio.playbackAttributes)
enum AudioPlaybackAttribute: String, AppEnum {
    case `repeat`, shuffle
    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [.repeat: "Repeat", .shuffle: "Shuffle"]
}

/// Where Siri may ask a title to go in the queue; this app plays it now.
@available(iOS 27, *)
@AppEnum(schema: .audio.queueInsertionLocation)
enum AudioQueueLocation: String, AppEnum {
    case next, tail
    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [.next: "Play Next", .tail: "Play Last"]
}

/// The schema's answer to a warm up of the queue; this app warms up nothing
/// and finds none.
@available(iOS 27, *)
@AppEntity(schema: .audio.warmupAudioQueueResult)
struct AudioWarmupResult: AppEntity {
    struct Query: EntityStringQuery {
        func entities(for identifiers: [String]) async throws -> [AudioWarmupResult] { [] }
        func entities(matching string: String) async throws -> [AudioWarmupResult] { [] }
    }
    static let defaultQuery = Query()
    let id: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(id)") }
}

/// What Siri's play starts: a title through the one door of continue
/// listening, a list through the one start of lists, a show by its episode.
@available(iOS 27, *)
@MainActor
enum SiriPlay {
    static func run(_ start: AudioStart, shuffled: Bool, bringsAppToFront: SiriDoors.Front) async throws {
        let doors = SiriDoors.current
        switch start {
        case .item(let itemId):
            try await doors.resume(itemId, bringsAppToFront)
        case .episode(let id):
            let itemId = await PodcastEpisodeQuery.offMain { EpisodeOffer.inner(of: id, in: $0) }
            try await doors.resume(itemId, bringsAppToFront)
        case .list(let listId):
            try await PlaylistStart.run(listId: listId, shuffled: shuffled, in: PlaylistQuery.lists(),
                                        bringsAppToFront: bringsAppToFront)
        case .show(let showId):
            let show = doors.shows().first { $0.id == showId }
            guard let pick = show.flatMap({ EpisodeOffer.showStart($0) { doors.heard($0) } }) else {
                Logger.library.notice("SIRI show starts nothing found=\(show != nil)")
                _ = try await bringsAppToFront()
                // Said the way a list that starts nothing says it.
                doors.say(String(localized: "This show has nothing to play right now."), .nothingYet)
                return
            }
            try await doors.resume(pick, bringsAppToFront)
        }
    }
}

/// Siri's "play" for this app: the title goes through the one door of
/// continue listening (`ResumeListeningIntent.run`), in the background,
/// and the app comes to the front only to say it found nothing.
@available(iOS 27, *)
@AppIntent(schema: .audio.playAudio)
struct PlayAudioIntent: AppIntent {
    var audioEntity: PlayableAudio
    var playbackAttributes: Set<AudioPlaybackAttribute>
    var queueLocation: AudioQueueLocation?
    var warmupAudioQueueResult: AudioWarmupResult?

    static var supportedModes: IntentModes { [.background, .foreground(.dynamic)] }

    @MainActor
    func perform() async throws -> some IntentResult {
        if !playbackAttributes.isEmpty || queueLocation != nil {
            // A title plays from where it stands and now; only a list follows
            // the shuffle (below), every other wish is noted, not followed.
            Logger.library.notice("SIRI play attributes=\(playbackAttributes.map(\.rawValue).sorted(), privacy: .public) queue=\(queueLocation?.rawValue ?? "none", privacy: .public) not followed")
        }
        try await SiriPlay.run(audioEntity.start, shuffled: playbackAttributes.contains(.shuffle)) {
            try await bringsAppToFront()
        }
        return .result()
    }
}

/// The entity the lock screen's title stands for, so Siri knows what plays
/// (`MPNowPlayingInfoPropertyAppEntityIdentifiers`): a book with its outward
/// id. Worked out once per title, because the info is written on every
/// event of the playback. A found entity holds for its title while the
/// owner register keeps its stand: a sign out or a change of server names
/// the title anew. An empty answer holds under the same stand and for at
/// most `emptyHolds` seconds: a book often plays for days, its owner comes
/// with the next full load, and a salt the locked keychain did not give
/// comes without an event.
@available(iOS 27, *)
@MainActor
enum NowPlayingEntities {
    /// How long an empty answer holds when nothing else changes.
    nonisolated static let emptyHolds: TimeInterval = 60

    private static var memo: (itemId: String?, identifiers: [MPAppEntityIdentifier], generation: Int, at: Date)?

    /// Whether a kept answer still holds for this title under the same
    /// register stand: a found entity always, an empty one within its time.
    nonisolated static func holds(itemId: String?, identifiers: Int, generation: Int, at: Date,
                                  for asked: String?, generation now: Int, now date: Date) -> Bool {
        guard itemId == asked, generation == now else { return false }
        return identifiers > 0 || date.timeIntervalSince(at) < emptyHolds
    }

    /// The outward id of the playing title, when it is a book on offer.
    nonisolated static func ref(forItem itemId: String?, tagOf: (String) -> String?) -> String? {
        guard let itemId, ItemNamespace.of(itemId) == nil else { return nil }
        return OutwardItemRef.ref(itemId: itemId, serverTag: tagOf(itemId))
    }

    /// The identifiers for the playing title; the device's tags are read
    /// only when the kept answer no longer holds, and only for a library id.
    static func identifiers(forItem itemId: String?,
                            tagOf: () -> ((String) -> String?)? = { (BookStock.own ?? BookStock()).tags() },
                            generation: Int = OutwardServerTag.registerGeneration,
                            now: Date = Date()) -> [MPAppEntityIdentifier] {
        if let memo, holds(itemId: memo.itemId, identifiers: memo.identifiers.count, generation: memo.generation,
                           at: memo.at, for: itemId, generation: generation, now: now) {
            return memo.identifiers
        }
        var identifiers: [MPAppEntityIdentifier] = []
        if let itemId, ItemNamespace.of(itemId) == nil, let tags = tagOf(),
           let ref = ref(forItem: itemId, tagOf: tags),
           let identifier = MPAppEntityIdentifier(entityIdentifier: EntityIdentifier(for: AudiobookEntity.self, identifier: ref)) {
            identifiers = [identifier]
        }
        memo = (itemId, identifiers, generation, now)
        return identifiers
    }
}

// MARK: - Spotlight (iOS 27)

@available(iOS 27, *)
extension AudiobookEntity: IndexedEntity {}

@available(iOS 27, *)
extension PodcastShowEntity: IndexedEntity {}

/// The books and the shows in the device's search: the one place that adds
/// them and takes them out. Each pass sets the index of one kind to what is
/// on offer now (the books with an outward id, the shows with an episode on
/// offer): all entities of this kind out, the ones on offer in. So a book
/// that left, a server under a new name (a new tag) and a new server need no
/// list of the indexed books; no store keeps an outward id. The prints
/// indexed last (every field of each entity) are kept per kind in this
/// process only, so a pass with the same entities does nothing and a renamed
/// book or show is a change. A sign out takes every book out; the shows are
/// subscribed on this device and stay.
///
/// Passes and the sign out run one at a time, in the order they are asked
/// (`line`): each waits for the one before. A pass that suspends at the
/// index can so never write after a sign out that came later, and a pass
/// that starts after the sign out, from a load still under way, finds no
/// one signed in and adds nothing.
///
/// No call holds the line for ever (`answerLimit`): one the service does not
/// answer in time is given up and its kind unknown. It cannot be taken back,
/// so its late answer is judged (`late`): books an old add puts in after a
/// sign out are taken out once more. A removal that did not succeed is owed
/// (`Debt`), also past an end of the app, and asked again by the next pass
/// and at the next start.
@available(iOS 27, *)
@MainActor
enum SpotlightIndex {
    /// What the index keeps between two calls. The app has one; a witness
    /// binds one of its own to its task (`ownStand`).
    final class Stand {
        /// The last pass or sign out asked for; the next one waits for it.
        var line: Task<Void, Never>?
        let bookKind: Kind<AudiobookEntity>
        let showKind: Kind<PodcastShowEntity>
        /// The pass of the shows asked and not begun yet; the writes of one
        /// turn ask one pass.
        var showsAsked: Task<Void, Never>?
        /// The books of a server left that may still be in the search.
        let debt: Debt
        /// Removals of the books asked and not begun yet.
        var forgets = 0
        /// How long the next call is waited for; a witness hands in its own.
        var limit: @MainActor () -> Duration = { SpotlightIndex.answerLimit }

        init(books: Index<AudiobookEntity>, shows: Index<PodcastShowEntity>, debt: Debt = .ofTheStand()) {
            self.debt = debt
            bookKind = Kind(index: books, prints: nil, name: "books")
            showKind = Kind(index: shows, prints: nil, name: "shows")
        }
    }

    /// The stand of one task and every task it starts; nil in the app.
    @TaskLocal static var ownStand: Stand?

    /// Whether the books of a server left may still be in the search. Set
    /// when their removal is asked, ended when the index is known to hold
    /// none of them, so it outlives an end of the app in between.
    struct Debt {
        var read: @MainActor () -> Bool
        var write: @MainActor (Bool) -> Void
        /// Whether the start still has to take a sign out under a build
        /// without this mark as owed, and the note that it did.
        var oldSignOutIsOpen: @MainActor () -> Bool = { false }
        var closeOldSignOut: @MainActor () -> Void = {}

        /// The app's, in the settings of this device.
        static var kept: Debt {
            Debt(read: { AppStorageKeys.bool(AppStorageKeys.searchBooksOwed) },
                 write: { AppStorageKeys.set($0 ? true : nil, for: AppStorageKeys.searchBooksOwed) },
                 oldSignOutIsOpen: { !AppStorageKeys.bool(AppStorageKeys.searchBooksOldSignOut) },
                 closeOldSignOut: { AppStorageKeys.set(true, for: AppStorageKeys.searchBooksOldSignOut) })
        }

        private final class Owed { var value = false }

        /// One that ends with its stand.
        static func ofTheStand() -> Debt {
            let owed = Owed()
            return Debt(read: { owed.value }, write: { owed.value = $0 })
        }
    }

    /// How long a pass waits for one answer of the index. The service has
    /// taken 37 s under load, so a slow answer is not given up; without a
    /// limit one call it never answers would hold every later pass and the
    /// removal after a sign out.
    nonisolated static let answerLimit: Duration = .seconds(120)

    /// What the late answer of a call given up does.
    nonisolated enum Late: String {
        /// No call came after it: the index holds what it left.
        case counts
        /// It changes nothing the last work wants.
        case nothing
        /// It may have taken out what a later call added: the next pass
        /// sets the kind anew.
        case unknown
        /// It put entities in that the last work does not want: that work
        /// runs once more.
        case again
    }

    /// Whether someone is signed in to Audiobookshelf; an access that cannot
    /// be read yet counts as signed in.
    static func isSomeoneSignedIn() -> Bool { AppSession.shared.authViewModel.isLoggedIn }

    /// The same question at the launch, from the keychain alone: a session
    /// made there, before the first unlock, would hold an access it could
    /// not read.
    static func holdsSignIn() -> Bool {
        SignInState.of(url: KeychainStore.read(forKey: KeychainKey.serverURL),
                       token: KeychainStore.read(forKey: KeychainKey.apiToken)).signedIn
    }

    /// What the late answer of a call does that would leave `outcome` in the
    /// index: nothing for a removal, the prints of the offer for an add.
    /// `wanted` is what the last work wants there. A removal never runs that
    /// work again, so two slow calls cannot ask each other for ever. An add
    /// that failed late may still have put a part in. Pure.
    nonisolated static func late(leaving outcome: Set<String>, failed: Bool, isLast: Bool, wanted: Set<String>) -> Late {
        if isLast { return failed ? .nothing : .counts }
        if outcome == wanted { return .nothing }
        return outcome.isEmpty ? .unknown : .again
    }

    private static let appStand: Stand = {
        let books = Index<AudiobookEntity>(
            removeAll: { try await CSSearchableIndex.default().deleteAppEntities(ofType: AudiobookEntity.self) },
            add: { try await CSSearchableIndex.default().indexAppEntities($0) },
            asksTheSystem: true)
        let shows = Index<PodcastShowEntity>(
            removeAll: { try await CSSearchableIndex.default().deleteAppEntities(ofType: PodcastShowEntity.self) },
            add: { try await CSSearchableIndex.default().indexAppEntities($0) },
            asksTheSystem: true)
        return Stand(books: atStart(books), shows: atStart(shows), debt: .kept)
    }()

    private static var stand: Stand { ownStand ?? appStand }

    /// Waits for everything asked before; a witness of a removal in line
    /// (`forgetInLine`) reads the index after it.
    static func settled() async {
        await inLine {}
    }

    /// Runs `work` after everything asked before it.
    private static func inLine(_ work: @escaping @MainActor () async -> Void) async {
        await queue(work).value
    }

    /// Puts `work` into the line and gives the task that runs it.
    @discardableResult
    private static func queue(_ work: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
        let stand = stand
        let previous = stand.line
        let next = Task { @MainActor in
            await previous?.value
            await work()
        }
        stand.line = next
        return next
    }

    /// What a pass does with the index.
    enum Pass: Equatable {
        case keep
        case replace
    }

    /// The index of one kind as the app uses it; a witness stands in for
    /// the system.
    struct Index<Entity>: Sendable {
        var removeAll: @MainActor @Sendable () async throws -> Void
        var add: @MainActor @Sendable ([Entity]) async throws -> Void
        /// Whether the calls go to the system's service, which may take
        /// minutes to answer.
        var asksTheSystem = false
    }

    /// The index a kind of the app starts with: `system`, and in the host
    /// of the unit tests one that answers at once and keeps nothing. The
    /// host starts passes of its own, and one the service does not answer
    /// would hold every case behind it in line.
    private static func atStart<Entity>(_ system: Index<Entity>) -> Index<Entity> {
        #if DEBUG
        // The unit test host only: a journey runs the app as it is.
        if TestProcess.isUnitTestHost { return Index(removeAll: {}, add: { _ in }) }
        #endif
        return system
    }

    /// The books' index of one task and every task it starts, ahead of
    /// `index`: a witness binds its own here, and a sign-in running beside
    /// it in another task never reaches it. Nil in the app.
    @TaskLocal static var taskIndex: Index<AudiobookEntity>?

    /// The index the books go to: the task's own, else the process's.
    private static var bookIndex: Index<AudiobookEntity> { taskIndex ?? index }

    /// One kind of the index: its seam, the prints indexed last in this
    /// process (nil when unknown), and its name in the log.
    final class Kind<Entity> {
        var index: Index<Entity>
        var prints: Set<String>?
        let name: String
        /// How many calls went to the index; the number of the last one.
        var calls = 0
        /// The adds given up and not answered yet: each may still put its
        /// entities in.
        var openAdds = 0
        /// The work asked once more for a late answer and not begun yet.
        var repeats = 0
        /// The prints the last work wants in the index, and that work.
        var wanted: Set<String> = []
        var again: (@MainActor () async -> Void)?

        init(index: Index<Entity>, prints: Set<String>?, name: String) {
            self.index = index
            self.prints = prints
            self.name = name
        }
    }

    /// The index did not answer within the limit.
    struct NoAnswer: Error {}

    /// The answer of one call, and whether its caller went on without it.
    private final class Answer {
        var result: Result<Void, any Error>?
        var isGivenUp = false
    }

    /// Sends one call to the index of `kind` and waits for its answer, at
    /// most the limit of the stand; `outcome` is what the call leaves there.
    /// Past the limit it throws and the line goes on. The call itself cannot
    /// be taken back: `answeredLate` deals with its answer.
    private static func ask<Entity>(_ kind: Kind<Entity>, leaving outcome: Set<String>,
                                    _ call: @escaping @MainActor () async throws -> Void) async throws {
        let stand = stand
        kind.calls += 1
        let number = kind.calls
        let answer = Answer()
        let running = Task { @MainActor in
            do {
                try await call()
                answer.result = .success(())
            } catch {
                answer.result = .failure(error)
                // Thrown on by the caller below, or named here when it is gone.
                if answer.isGivenUp {
                    Logger.library.error("SPOTLIGHT \(kind.name, privacy: .public) failed late: \(FailureReason.of(error), privacy: .public)")
                }
            }
            if answer.isGivenUp { answeredLate(kind, call: number, leaving: outcome, answer) }
        }
        await WaitLimit.wait(for: running, atMost: stand.limit())
        guard let result = answer.result else {
            answer.isGivenUp = true
            if !outcome.isEmpty { kind.openAdds += 1 }
            throw NoAnswer()
        }
        try result.get()
    }

    /// The answer of a call given up. The kind is unknown from here on, and
    /// once more in line: a pass under way ends with prints of its own.
    private static func answeredLate<Entity>(_ kind: Kind<Entity>, call: Int, leaving outcome: Set<String>, _ answer: Answer) {
        if !outcome.isEmpty { kind.openAdds -= 1 }
        var failed = false
        if case .failure = answer.result { failed = true }
        let step = late(leaving: outcome, failed: failed, isLast: call == kind.calls, wanted: kind.wanted)
        Logger.library.notice("SPOTLIGHT \(kind.name, privacy: .public) answered late: \(step.rawValue, privacy: .public)")
        switch step {
        case .counts: kind.prints = outcome
        case .nothing: break
        case .unknown:
            kind.prints = nil
            queue { kind.prints = nil }
        case .again:
            kind.prints = nil
            kind.repeats += 1
            queue {
                kind.repeats -= 1
                kind.prints = nil
                await kind.again?()
            }
        }
        settleDebt()
    }

    /// The books of the server left are out for certain: the index is known,
    /// no removal and no work asked once more waits in line, and no add given
    /// up can still put books in.
    private static func settleDebt() {
        let stand = stand
        let books = stand.bookKind
        guard stand.debt.read(), books.prints != nil else { return }
        guard stand.forgets == 0, books.openAdds == 0, books.repeats == 0 else { return }
        stand.debt.write(false)
    }

    /// Takes the books of a server left out once more when their removal did
    /// not succeed, and not while `holds`. Every pass that does not set the
    /// books itself asks here, in line.
    private static func removeOwed(unless holds: @MainActor () -> Bool = { false }) async {
        guard stand.debt.read(), stand.bookKind.prints == nil, stand.forgets == 0, !holds() else { return }
        await removeBooks()
    }

    /// The start of the app: a removal the last process did not see through
    /// is asked again. A sign out under a build that kept no debt is taken
    /// as owed once, at the first start with no one signed in. Nothing owed
    /// asks nothing.
    static func removeOwedAtStart(signedIn: @MainActor () -> Bool = { SpotlightIndex.holdsSignIn() }) {
        let debt = stand.debt
        if debt.oldSignOutIsOpen(), !signedIn() {
            // Written first: an end of the app in between asks once more.
            debt.write(true)
            debt.closeOldSignOut()
        }
        guard debt.read() else { return }
        Logger.library.notice("SPOTLIGHT books of a server left are removed at the start")
        forgetInLine()
    }

    /// The seams of the two kinds, where a witness stands in for the system.
    static var index: Index<AudiobookEntity> {
        get { stand.bookKind.index }
        set { stand.bookKind.index = newValue }
    }

    static var showIndex: Index<PodcastShowEntity> {
        get { stand.showKind.index }
        set { stand.showKind.index = newValue }
    }

    /// Whether a pass with `offer` changes the index: not when it holds
    /// exactly these prints already.
    nonisolated static func pass(offer: Set<String>, indexed: Set<String>?) -> Pass {
        offer == indexed ? .keep : .replace
    }

    /// What a pass compares for one entity: every stored field, read from
    /// the entity itself, so a field that joins the entity joins the print
    /// without a list.
    nonisolated static func fingerprint<Entity>(_ entity: Entity) -> String {
        Mirror(reflecting: entity).children
            .map { "\($0.label ?? ""):\(String(describing: $0.value))" }
            .joined(separator: "\u{1F}")
    }

    /// The prints of `offer`, worked out off the main actor: a print reads
    /// every field of every entity, too much for the actor that draws the
    /// screen when the library is large.
    nonisolated static func prints<Entity: Sendable>(of offer: [Entity]) async -> Set<String> {
        // detached because a nonisolated async function runs on its caller's
        // executor, and every pass runs on the main actor.
        await Task.detached(priority: .userInitiated) { Set(offer.map(fingerprint)) }.value
    }

    /// Asks a pass of the shows. Every writer of what
    /// `PodcastShowSources.active()` reads calls here: the subscriptions,
    /// the server's shows and their archive, and the switch of the sources.
    /// The pass keeps the index when the prints are the same.
    @discardableResult
    static func showsChanged(shows: @escaping @MainActor () -> [PodcastShowEntity] = { PodcastShowQuery.shows() },
                             showsRead: @escaping @MainActor () -> Bool = { PodcastShowSources.absShowsRead() }) -> Task<Void, Never> {
        let stand = stand
        if let showsAsked = stand.showsAsked { return showsAsked }
        let asked = Task { @MainActor in
            stand.showsAsked = nil
            await reconcileShows(shows: shows, showsRead: showsRead)
        }
        stand.showsAsked = asked
        return asked
    }

    /// The books a pass offers, or nil when the reading is not known: rows
    /// that did not read, or a device without its salt or register, offer
    /// no book though the library holds them. Pure.
    nonisolated static func knownOffer(_ books: [BookEntity], rowsRead: Bool, tagsKnown: Bool) -> [BookEntity]? {
        rowsRead && tagsKnown ? books : nil
    }

    /// The shows a pass offers, or nil while the server's shows are not
    /// read: the subscriptions alone are not the shows on offer. Pure.
    nonisolated static func showsOffer(_ shows: [PodcastShowEntity], serverShowsRead: Bool) -> [PodcastShowEntity]? {
        serverShowsRead ? shows : nil
    }

    /// Sets the index to the books on offer, in line. Without anyone signed
    /// in a pass adds nothing; an offer that is not known (nil) leaves the
    /// index as it is.
    static func reconcile(books: @escaping @MainActor () async -> [BookEntity]? = {
        let now = await BookQuery.current()
        return SpotlightIndex.knownOffer(BookQuery.books(from: now.items, tagOf: now.tagOf),
                                         rowsRead: now.rowsRead, tagsKnown: now.tagsKnown)
    }, signedIn: @escaping @MainActor () -> Bool = { SpotlightIndex.isSomeoneSignedIn() }) async {
        await inLine { await passOfBooks(books: books, signedIn: signedIn) }
    }

    private static func passOfBooks(books: @escaping @MainActor () async -> [BookEntity]?,
                                    signedIn: @escaping @MainActor () -> Bool) async {
        guard signedIn() else {
            Logger.library.notice("SPOTLIGHT pass skipped: no one signed in")
            return await removeOwed()
        }
        guard let known = await books() else {
            Logger.library.notice("SPOTLIGHT books kept: the library or its tags did not read")
            return await removeOwed()
        }
        await replace(known.map(AudiobookEntity.init), in: bookIndex, of: stand.bookKind) {
            await passOfBooks(books: books, signedIn: signedIn)
        }
        settleDebt()
    }

    /// Sets the index to the shows on offer, in line. The shows do not ask
    /// who is signed in to Audiobookshelf: they come from their feeds. Only
    /// a removal still owed asks it: with someone signed in the books in the
    /// index may be theirs, and the pass of the books deals with the debt.
    static func reconcileShows(shows: @escaping @MainActor () -> [PodcastShowEntity] = { PodcastShowQuery.shows() },
                               showsRead: @escaping @MainActor () -> Bool = { PodcastShowSources.absShowsRead() },
                               signedIn: @escaping @MainActor () -> Bool = { SpotlightIndex.isSomeoneSignedIn() }) async {
        await inLine { await passOfShows(shows: shows, showsRead: showsRead, signedIn: signedIn) }
    }

    private static func passOfShows(shows: @escaping @MainActor () -> [PodcastShowEntity],
                                    showsRead: @escaping @MainActor () -> Bool,
                                    signedIn: @escaping @MainActor () -> Bool) async {
        await removeOwed(unless: signedIn)
        guard let known = showsOffer(shows(), serverShowsRead: showsRead()) else {
            Logger.library.notice("SPOTLIGHT shows kept: the server's shows are not read yet")
            return
        }
        await replace(known, in: stand.showKind.index, of: stand.showKind) {
            await passOfShows(shows: shows, showsRead: showsRead, signedIn: signedIn)
        }
    }

    /// Sets `index` to `offer` unless the kind holds exactly these prints,
    /// and notes the prints it holds now. A failure or no answer leaves them
    /// unknown (nil), so the next pass sets it again. The pass stays in line
    /// while the prints are worked out beside it. `index` is the kind's seam,
    /// or the task's own for the books (`taskIndex`); `again` is the pass
    /// itself, for the late answer of an older call.
    private static func replace<Entity: IndexedEntity>(
        _ offer: [Entity], in index: Index<Entity>, of kind: Kind<Entity>, again: @escaping @MainActor () async -> Void
    ) async {
        let printed = await Self.prints(of: offer)
        guard pass(offer: printed, indexed: kind.prints) == .replace else { return }
        kind.prints = nil
        kind.wanted = printed
        kind.again = again
        do {
            try await ask(kind, leaving: []) { try await index.removeAll() }
            if !offer.isEmpty { try await ask(kind, leaving: printed) { try await index.add(offer) } }
            kind.prints = printed
            Logger.library.notice("SPOTLIGHT \(kind.name, privacy: .public) indexed=\(offer.count)")
        } catch {
            Logger.library.error("SPOTLIGHT \(kind.name, privacy: .public) not indexed: \(FailureReason.of(error), privacy: .public)")
        }
    }

    /// Takes every book out of the index in line without waiting for it: the
    /// sign in and the sign out go on (measured on iOS 27: 0.6 to 7 s, under
    /// load 37 s), and a pass asked after still runs after it.
    static func forgetInLine() {
        queueRemoval()
    }

    /// Takes every book out of the index, in line, and waits for it.
    static func forget() async {
        await queueRemoval().value
    }

    /// The removal of every book as both ways ask it. It is owed from here
    /// on, before it runs, so an end of the app does not lose it.
    @discardableResult
    private static func queueRemoval() -> Task<Void, Never> {
        let stand = stand
        stand.forgets += 1
        stand.debt.write(true)
        return queue {
            stand.forgets -= 1
            await removeBooks()
        }
    }

    /// The removal of every book, run in line.
    private static func removeBooks() async {
        let kind = stand.bookKind
        let index = bookIndex
        kind.prints = nil
        kind.wanted = []
        kind.again = { await removeBooks() }
        do {
            try await ask(kind, leaving: []) { try await index.removeAll() }
            kind.prints = []
            Logger.library.notice("SPOTLIGHT books removed")
        } catch {
            Logger.library.error("SPOTLIGHT books not removed: \(FailureReason.of(error), privacy: .public)")
        }
        settleDebt()
    }
}

/// A tap on a book in Spotlight: the app opens the book's page and plays
/// nothing (`BookPageRequest`). Spotlight asks an entity's open intent.
@available(iOS 27, *)
struct OpenAudiobookIntent: OpenIntent {
    static let title: LocalizedStringResource = "Open Audiobook"

    @Parameter(title: "Book")
    var target: AudiobookEntity

    @MainActor
    func perform() async throws -> some IntentResult {
        Logger.library.notice("SPOTLIGHT opens a book's page")
        BookPageRequest.ask(target.itemId)
        return .result()
    }
}

/// "Play [book]": opens the app and starts this specific book.
struct PlayBookIntent: AppIntent {
    static let title: LocalizedStringResource = "Play Audiobook"
    static let description = IntentDescription("Plays a specific audiobook from your library.")
    static let openAppWhenRun = true

    @Parameter(title: "Book")
    var book: BookEntity

    @MainActor
    func perform() async throws -> some IntentResult {
        ResumeRequest.pendingItemId = book.itemId
        NotificationCenter.default.post(name: .resumeLastBookRequested, object: nil)
        return .result()
    }
}

// MARK: - "Start [routine]"

/// A routine for the Siri parameter: a list of this device with a rule.
struct RoutineEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Routine"
    static let defaultQuery = RoutineQuery()

    let id: String
    let name: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)")
    }
}

struct RoutineQuery: EntityStringQuery {
    /// The routines among the lists, in the lists' order; a list without a
    /// rule is no routine and is not offered.
    nonisolated static func routines(from lists: [MaerPlaylists.Playlist]) -> [RoutineEntity] {
        lists.filter(\.isRoutine).map { RoutineEntity(id: $0.id, name: $0.name) }
    }

    /// The lists of this device: the one grip on them for Siri and Shortcuts.
    @MainActor
    static func lists() -> MaerPlaylists { .shared }

    @MainActor
    private func allRoutines() -> [RoutineEntity] {
        Self.routines(from: Self.lists().playlists)
    }

    func entities(for identifiers: [String]) async throws -> [RoutineEntity] {
        EntityPick.picked(identifiers, from: await allRoutines(), id: \.id)
    }

    func entities(matching string: String) async throws -> [RoutineEntity] {
        await allRoutines().filter { $0.name.localizedCaseInsensitiveContains(string) }
    }

    func suggestedEntities() async throws -> [RoutineEntity] {
        await allRoutines()
    }
}

/// "Start [routine]": opens the app and starts this routine, the same
/// start as its card on Start.
struct PlayRoutineIntent: AppIntent {
    static let title: LocalizedStringResource = "Start Routine"
    static let description = IntentDescription("Starts one of your routines.")
    static let openAppWhenRun = true

    @Parameter(title: "Routine")
    var routine: RoutineEntity

    @MainActor
    func perform() async throws -> some IntentResult {
        // The newest request wins: an older one still waiting gives way,
        // and its line says which.
        if let standing = ResumeRequest.standing(routineId: ResumeRequest.pendingRoutineId, pending: ResumeRequest.pending,
                                                 itemId: ResumeRequest.pendingItemId) {
            Logger.library.notice("ROUTINE request \(LogId.of(routine.id), privacy: .public) replaces a waiting request: \(standing, privacy: .public)")
        }
        ResumeRequest.pending = false
        ResumeRequest.pendingItemId = nil
        ResumeRequest.pendingRoutineId = routine.id
        NotificationCenter.default.post(name: .resumeLastBookRequested, object: nil)
        return .result()
    }
}

extension MaerPlaylists {
    /// The shortcuts learn the routines anew: their phrases name them.
    static let refreshShortcuts: @MainActor () -> Void = { MaerShortcuts.updateAppShortcutParameters() }
}

struct DriveModeIntent: AppIntent {
    static let title: LocalizedStringResource = "Drive Mode"
    static let description = IntentDescription("Opens the big-button drive layout.")
    static let openAppWhenRun = true
    /// Not offered in Shortcuts while drive mode's gate is closed.
    static var isDiscoverable: Bool { DriveModeGate.isOpen }

    @MainActor
    func perform() async throws -> some IntentResult {
        DriveModeController.shared.enter()
        return .result()
    }
}

struct MaerShortcuts: AppShortcutsProvider {
    // Drive mode has no phrase here while its gate is closed
    // (`DriveModeGate`); the builder takes no condition but `#available`.
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: ContinueListeningIntent(),
            // Every intent carries a form with the word "app": Siri hears
            // the bare name as the German word for "more", so people say
            // "in der Maer-App" or "von der App Maer", and those forms must
            // be registered or Siri takes the generic media intent instead
            // (measured on a device, 14.09.2026).
            phrases: [
                "Continue listening in \(.applicationName)",
                "Continue listening in the \(.applicationName) app",
                "Resume my audiobook in \(.applicationName)",
                "Resume my audiobook in the \(.applicationName) app",
                "Weiterhören in \(.applicationName)",
                "Weiterhören in der \(.applicationName)-App",
                "Weiterhören mit der App \(.applicationName)",
                "Höre mein Hörbuch in \(.applicationName) weiter",
                "Höre mein Hörbuch in der \(.applicationName)-App weiter"
            ],
            shortTitle: "Continue Listening",
            systemImageName: "play.fill"
        )
        AppShortcut(
            intent: PlayBookIntent(),
            phrases: [
                "Play \(\.$book) in \(.applicationName)",
                "Play \(\.$book) in the \(.applicationName) app",
                "Play \(\.$book) with the \(.applicationName) app",
                "Spiele \(\.$book) in \(.applicationName)",
                "Spiele \(\.$book) in der \(.applicationName)-App",
                "Spiele \(\.$book) mit der App \(.applicationName)",
                "Spiele \(\.$book) von der App \(.applicationName)",
                "Spiel \(\.$book) von der App \(.applicationName)",
                "Spiel \(\.$book) in der \(.applicationName)-App"
            ],
            shortTitle: "Play Audiobook",
            systemImageName: "book.fill"
        )
        AppShortcut(
            intent: PlayRoutineIntent(),
            phrases: [
                "Start \(\.$routine) in \(.applicationName)",
                "Start \(\.$routine) in the \(.applicationName) app",
                "Start \(\.$routine) with the \(.applicationName) app",
                "Starte \(\.$routine) in \(.applicationName)",
                "Starte \(\.$routine) in der \(.applicationName)-App",
                "Starte \(\.$routine) mit der App \(.applicationName)",
                "Starte \(\.$routine) von der App \(.applicationName)"
            ],
            shortTitle: "Start Routine",
            systemImageName: "music.note.list"
        )
    }
}
