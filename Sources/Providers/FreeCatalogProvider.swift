// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import OSLog

/// Playback resolution for the free-catalog rows. Owns the
/// `lv:` (LibriVox book), `lva:` (archive.org item), `jam:` (Jamendo
/// track) and `mso:` (Musopen recording) namespaces. NOT a library source: `isAvailable` stays false (no
/// tab, no search fan-out). The Discover rows remember their items here and
/// the player routes by prefix like everywhere else.
@MainActor
final class FreeCatalogProvider: AudioProvider {
    static var shared: FreeCatalogProvider {
        #if DEBUG
        if let testShared { return testShared }
        #endif
        return theApps
    }

    #if DEBUG
    /// Test seam: a provider of a witness's own in place of the app's, for
    /// the task that set it and the tasks that task starts.
    @TaskLocal static var testShared: FreeCatalogProvider?
    #endif

    private static let theApps: FreeCatalogProvider = {
        // The first open reads the kept items and the bars from the disk.
        let signpost = PerfSignpost.startStep(.freeCatalogOpen)
        let provider = FreeCatalogProvider(ablage: .documents, reader: CatalogIndexShelfReader.shared,
                                           enabledSources: { Set(CatalogIndexRun.sources(.live).map(\.rawValue)) })
        signpost.end()
        return provider
    }()

    /// Asks Jamendo for one track by its id; the app's client, a witness's own.
    var fetchJamendoTrack: (String) async throws -> JamendoTrack? = { try await JamendoClient.track(id: $0) }
    /// Asks LibriVox for one book by its number; the app's client, a witness's own.
    var fetchLibriVoxBook: (String) async throws -> LibriVoxBook? = { try await LibriVoxClient.book(id: $0) }
    /// Whether Jamendo may be asked: the switch of the source.
    var jamendoAllowed: () -> Bool = { AppStorageKeys.jamendoActive }
    /// Asks Commons for one Musopen recording by its page id; the app's client, a witness's own.
    var fetchMusopenRecording: (Int) async throws -> MusopenCatalog.Recording? = { try await MusopenClient.recording(pageId: $0) }
    /// Whether Commons may be asked for the recordings: the switch of the source.
    var musopenAllowed: () -> Bool = { ExternalSources.isAllowed(ExternalSources.musopen) }
    /// Whether the person laid this title down themselves: begun, or put into
    /// a playlist. Such a title plays with its source switched off, also
    /// after a restart, when only its address is known and the source has to
    /// name its sound once more. A download plays from its kept detail.
    var isOwn: (String) -> Bool = { FreeCatalogProvider.isOwn($0, playlists: MaerPlaylists.shared) }

    static func isOwn(_ id: String, playlists: MaerPlaylists) -> Bool {
        ListeningStore.hasStand(id) || playlists.carriesId { $0 == id }
    }

    /// The provider over a given home of its documents; one for the app,
    /// others for witnesses. `reader` is the index that says which source
    /// answered (the app's own; a witness tells the provider itself).
    /// `enabledSources` names the sources of archive.org whose switch is on;
    /// without it all five count.
    init(ablage: Ablage, reader: CatalogIndexShelfReader? = nil,
         enabledSources: (@MainActor () -> Set<String>)? = nil) {
        self.ablage = ablage
        self.listensTo = reader
        self.enabledSources = enabledSources ?? { Set(CatalogIndexShelf.sources) }
        // A document there that does not read (before the first unlock) is
        // not an empty one: the memory starts empty, nothing is saved over it.
        keptUnread = ablage.liesUnreadInPlace(Self.keptDocument)
        kept = Self.readKept(ablage)
        for item in kept where itemsById[item.id] == nil { itemsById[item.id] = item }
        dropCovers()
        // The bars of the index outlast a restart. A bar document that does
        // not read, or reads in another form, is no empty one: no licence of
        // archive.org counts until the index answered for its source. No
        // document counts the same: the first write may have failed, so it
        // says nothing about the bars. Without a service every source
        // answers at the start. Only switched-on sources are held; the
        // document speaks for the sources it names (`BarsDocument`), one of
        // the old form for all five.
        switch ablage.loadNow(BarsDocument.self, name: Self.barsDocument) {
        case .loaded(let document):
            // A bar the document names no source for (an earlier form) is
            // held for every source until all switched-on ones answered.
            let bySource = (document.bySource ?? [:]).mapValues { Set($0) }
            barsBySource = bySource
            barsOfNoSource = Set(document.bars).subtracting(bySource.values.joined())
            spokenFor = Set(document.sources ?? CatalogIndexShelf.sources)
            settleBars()
        case .fresh:
            Logger.library.notice("CATALOG index bars held: no document, every switched-on source of archive.org until the index answered")
            // Every source switched off: nothing to wait for, the document comes now.
            if heldSources.isEmpty { saveBars() }
        case .corrupt: break
        }
        // The reader of the index tells the provider which source answered,
        // with the bars its answer carried; a witness without one tells it itself.
        if let reader {
            attaching = Task { [weak self] in
                let told: CatalogIndexShelfReader.Answered = { source in
                    let answer = await reader.bars(answeredBy: source)
                    await MainActor.run {
                        _ = self?.indexAnswered(source: source, barred: answer.bars, lifted: answer.lifts)
                    }
                }
                // A later run in the same process tells its changed bars too,
                // new ones and lifted ones.
                await reader.setOnChangedBars(told)
                await reader.setOnAnswered(told)
            }
        }
    }

    /// The reader of the index that tells this provider which source
    /// answered; nil when a witness tells it itself.
    let listensTo: CatalogIndexShelfReader?

    /// The listener being attached to the reader of the index.
    private var attaching: Task<Void, Never>?

    /// For witnesses: the listener is attached.
    func awaitAttached() async {
        await attaching?.value
    }

    /// The kept titles as the document holds them; a title kept before
    /// its rules existed reads readable too.
    private static func readKept(_ ablage: Ablage) -> [LibraryItem] {
        (ablage.loadNow([LibraryItem].self, name: keptDocument).value ?? []).map(FreeCatalog.catalogReadable).map(Self.jamendoReadable)
    }

    /// A kept Jamendo title whose names still carry HTML entities, as text;
    /// one without them is text already and passes unchanged.
    private static func jamendoReadable(_ item: LibraryItem) -> LibraryItem {
        guard item.id.hasPrefix(FreeCatalog.jamendoPrefix), var meta = item.media?.metadata else { return item }
        func text(_ stored: String) -> String {
            htmlCharactersDecoded(stored) == stored ? stored : htmlPlainText(stored)
        }
        meta.title = meta.title.map(text)
        meta.authorName = meta.authorName.map(text)
        var read = item
        read.media?.metadata = meta
        return read
    }

    /// The titles resolved for playback, with their metadata
    /// (`CatalogKeptItems`): every surface that names a catalog title by its
    /// id finds it from the first display on.
    nonisolated static let keptDocument = "catalog-kept-items.json"
    private var kept: [LibraryItem] = []
    private let ablage: Ablage
    /// The kept document was there and did not read: the memory holds only
    /// this run's titles (`keptThisRun`) until the document reads.
    private var keptUnread = false
    private var keptThisRun: [LibraryItem] = []
    private var pendingSave: Task<Void, Never>?

    /// For witnesses: the last save handed over has landed or failed.
    func awaitPendingSave() async {
        await pendingSave?.value
        await pendingBarSave?.value
    }

    var providerId: String { "freecatalog" }
    var mediaTypes: Set<MediaType> { [.audiobooks] }
    var keepsMarksOnDevice: Bool { true }
    func serverPlace(itemId: String) -> ServerPlace { .notKept }
    /// It downloads title by title: `mayKeep(itemId:)` asks the rights.
    var capabilities: ProviderCapabilities { [.downloadable] }
    var streamAuthHeaders: [String: String] { [:] }
    func mayKeep(itemId: String) -> Bool {
        // The index may state a bar after the row was shown.
        FreeCatalog.mayKeepOffline(itemId: itemId, statedLicence: statedLicence.contains(itemId) && !indexBarred.contains(itemId),
                                   gutenbergPublicDomain: gutenbergPublicDomain.contains(itemId))
    }
    /// The archive.org items whose record states a licence, as seen this run.
    private var statedLicence: Set<String> = []
    /// The items the index of the service bars from the library (`laden`
    /// false), until it lifts the bar; kept on the device across restarts.
    /// It follows from the bars of each source and changes only in
    /// `settleBars()`.
    private var indexBarred: Set<String> = []
    /// The bars by the source that bars them. Sources share archive.org
    /// identifiers: an item one source lets load stays barred while another
    /// source bars it.
    private var barsBySource: [String: Set<String>] = [:]
    /// Bars whose source is not known: from a document of an earlier form,
    /// or a row of the index whose collection names no source.
    private var barsOfNoSource: Set<String> = []
    /// The sources that answered in this process, and the items each one's
    /// answers let load.
    private var answeredHere: Set<String> = []
    private var liftsBySource: [String: Set<String>] = [:]
    /// The bars on the device (`indexBarred`), so they outlast a restart.
    nonisolated static let barsDocument = "catalog-index-bars.json"
    /// The document of the bars: the barred items, the sources it speaks
    /// for and which source bars which item (`bySource`). The old form, a
    /// bare list, speaks for all five; a build that wrote it knew no
    /// switches. A document without `bySource` names no source per bar; a
    /// build before it reads `bars` and leaves the rest.
    nonisolated struct BarsDocument: Codable, Equatable, Sendable {
        var bars: [String]
        var sources: [String]?
        var bySource: [String: [String]]?

        init(bars: [String], sources: [String]?, bySource: [String: [String]]? = nil) {
            self.bars = bars
            self.sources = sources
            self.bySource = bySource
        }

        init(from decoder: Decoder) throws {
            // The old form first; only a value of another type (an object)
            // goes on to the new form, every other failure throws, and what
            // is neither form throws there: another form, held as unread.
            do {
                bars = try decoder.singleValueContainer().decode([String].self)
                sources = nil
                bySource = nil
                return
            } catch DecodingError.typeMismatch {
                // No list: the new form, read below.
            }
            let keyed = try decoder.container(keyedBy: CodingKeys.self)
            bars = try keyed.decode([String].self, forKey: .bars)
            sources = try keyed.decodeIfPresent([String].self, forKey: .sources)
            bySource = try keyed.decodeIfPresent([String: [String]].self, forKey: .bySource)
        }
    }

    /// The sources of archive.org whose switch is on (the app's switches;
    /// all five for a witness that names none).
    private let enabledSources: @MainActor () -> Set<String>
    /// The sources whose bars this run knows: the document spoke for them,
    /// or the index answered for them in this run.
    private var spokenFor: Set<String> = []
    /// The switched-on sources of archive.org this run knows no bars of: a
    /// licence of theirs, or of a title naming none of them, does not count yet.
    private var heldSources: Set<String> {
        enabledSources().intersection(CatalogIndexShelf.sources).subtracting(spokenFor)
    }
    /// For witnesses: how often the bars were handed to the document.
    private(set) var barSaves = 0
    /// A write of the bars waits for its turn.
    private var barSaveQueued = false
    /// How often the whole union of the bars was built.
    private(set) var unionRebuilds = 0
    #if DEBUG
    /// The bars as they stand, and as a whole rebuild would give them.
    var barredNow: Set<String> { indexBarred }
    var barredRebuilt: Set<String> { barsBySource.values.reduce(into: barsOfNoSource) { $0.formUnion($1) } }
    #endif
    private var pendingBarSave: Task<Void, Never>?

    /// The index answered for `source` in this run, with the items its
    /// answer bars and the items it lets load, whose bar of this source it
    /// lifts in the same process; a bar of another source stays. When the
    /// last held source answered, the bars are written anew; says whether
    /// they were. `whole` false is a single row shown: it speaks for its
    /// source as before, but is no whole answer of it, so it does not count
    /// toward the fall of a bar of no known source.
    @discardableResult
    func indexAnswered(source: String, barred: Set<String> = [], lifted: Set<String> = [], whole: Bool = true) -> Bool {
        guard CatalogIndexShelf.sources.contains(source) else { return false }
        let wasHeld = heldSources.contains(source)
        // The change of this answer, so the bars follow it instead of being
        // built anew: what the source newly bars and what it no longer bars.
        // Read before the change and let go, so the change below works on
        // the one copy instead of copying the source's bars.
        let (added, removedOwn): (Set<String>, Set<String>) = {
            let own = barsBySource[source] ?? []
            return (barred.filter { !own.contains($0) }, lifted.filter { own.contains($0) && !barred.contains($0) })
        }()
        barsBySource[source, default: []].subtract(lifted)
        barsBySource[source, default: []].formUnion(barred)
        liftsBySource[source, default: []].subtract(barred)
        liftsBySource[source, default: []].formUnion(lifted)
        if whole { answeredHere.insert(source) }
        // A bar of no known source falls once every switched-on source
        // answered wholly in this process and one of them lets the item load:
        // none of them bars it, or its own set holds it. The first time all
        // answered, every source's lifts are taken out; after that only this
        // answer's, until the bars of no source grow again.
        var removedNoSource: Set<String> = []
        if enabledSources().intersection(CatalogIndexShelf.sources).isSubset(of: answeredHere) {
            let lifts = noSourceSettled ? lifted : Set(liftsBySource.values.joined())
            removedNoSource = lifts.filter { barsOfNoSource.contains($0) }
            barsOfNoSource.subtract(removedNoSource)
            noSourceSettled = true
        } else {
            noSourceSettled = false
        }
        settleBars(added: added, removed: removedOwn.union(removedNoSource))
        spokenFor.insert(source)
        if wasHeld, heldSources.isEmpty {
            Logger.library.notice("CATALOG index bars written anew: every switched-on source of archive.org answered in this run")
            saveBars()
            return true
        }
        let changed = !added.isEmpty || !removedOwn.isEmpty || !removedNoSource.isEmpty
        if changed, heldSources.isEmpty { saveBars() }
        return false
    }

    /// Whether the lifts of every source are out of the bars of no known
    /// source: false until all switched-on sources answered, and again
    /// whenever the bars of no source grow.
    private var noSourceSettled = false

    /// The one place the bars change: every source's bars and those of no
    /// known source together. With a change it is carried forward by the
    /// change alone (`BarUnion`); without one it is built whole, at the
    /// start of the provider.
    private func settleBars(added: Set<String>? = nil, removed: Set<String> = []) {
        let signpost = PerfSignpost.startStep(.settleBars)
        if let added {
            BarUnion.carry(&indexBarred, bySource: barsBySource, noSource: barsOfNoSource, added: added, removed: removed)
        } else {
            unionRebuilds += 1
            indexBarred = barsBySource.values.reduce(into: barsOfNoSource) { $0.formUnion($1) }
        }
        signpost.end(size: indexBarred.count)
    }

    /// Whether the caution holds this title of archive.org.
    private func heldByCaution(_ doc: ArchivePopularDoc) -> Bool {
        guard !heldSources.isEmpty else { return false }
        guard let source = CatalogIndexShelf.source(ofCollections: doc.collection?.values ?? []) else { return true }
        return heldSources.contains(source)
    }

    /// The bars into their document, sorted. The set follows wholly from
    /// the index read in this run, so an empty one is knowledge, not a
    /// failed read, and may replace a document that did not read. Such a
    /// document is removed first: a write over it keeps its rights, and it
    /// would not read either.
    /// Once per turn: every answer until the write runs is in it, the
    /// picture is taken when it runs, not when it was asked for.
    private func saveBars() {
        guard !barSaveQueued else { return }
        barSaveQueued = true
        barSaves += 1
        let previous = pendingBarSave
        pendingBarSave = Task { [weak self, ablage] in
            await previous?.value
            guard let self else { return }
            self.barSaveQueued = false
            let bySource = self.barsBySource.filter { !$0.value.isEmpty }.mapValues { Array($0).sorted() }
            let toSave = BarsDocument(bars: Array(self.indexBarred).sorted(), sources: Array(self.spokenFor).sorted(),
                                      bySource: bySource)
            let unread = ablage.liesUnreadInPlace(Self.barsDocument)
            do {
                if unread { try await ablage.remove(name: Self.barsDocument) }
                try await ablage.save(toSave, name: Self.barsDocument)
            } catch {
                Logger.library.error("CATALOG index bars not saved: \(FailureReason.of(error), privacy: .public)")
            }
        }
    }
    /// The Gutenberg readings whose record says public domain, as read this run.
    private var gutenbergPublicDomain: Set<String> = []
    /// The tracks of a Gutenberg work whose durations are estimated until
    /// they are read behind (`GutenbergWorks.start`).
    private var gutenbergEstimated: [String: Set<Int>] = [:]

    func estimatesDurations(itemId: String, beforeTrack index: Int) -> Bool {
        gutenbergEstimated[itemId]?.contains { $0 < index } ?? false
    }

    /// The works that answered an estimated start, so the real durations
    /// are asked of the same.
    private var gutenbergEstimatedBy: [String: GutenbergWorks] = [:]
    /// The works a title was asked of (a witness hands in its own): every
    /// later ask of that title goes there, the app's is always the one.
    private var gutenbergWorksOf: [String: GutenbergWorks] = [:]

    func resolveDurations(itemId: String) async -> Bool {
        guard gutenbergEstimated[itemId] != nil else { return true }
        guard let number = Int(itemId.dropFirst(FreeCatalog.gutenbergPrefix.count)) else { return false }
        let works = gutenbergEstimatedBy[itemId] ?? gutenbergWorks
        do {
            guard try await works.start(number: number, atBeginning: false) != nil else { return false }
            gutenbergEstimated[itemId] = nil
            gutenbergEstimatedBy[itemId] = nil
            return true
        } catch {
            Logger.library.notice("GUTENBERG \(LogId.of(itemId), privacy: .public) the real durations could not be read: \(FailureReason.of(error), privacy: .public)")
            return false
        }
    }
    /// Deliberately false. Discover-only surface, never a tab/search source.
    var isAvailable: Bool { false }

    /// The ONE moment the form is knowable: the item was just fetched to be
    /// played, so its collections are warm. Written onto the entry, which
    /// already travels between devices. Later nobody can answer this any more,
    /// because the collections live only in memory.
    ///
    /// An item whose collections say nothing gets NO form. It then behaves
    /// exactly as before (Continue keeps it, "Listen Again" never shows it).
    /// Guessing here would put a reading into the music row, and that is the
    /// one mistake this switch exists to prevent.
    func notePlaybackStarted(itemId: String) {
        guard let form = startedForm(itemId: itemId) else { return }
        ListeningStore.noteStartedForm(itemId, form: form, atMs: Date().timeIntervalSince1970 * 1000)
    }

    /// The form the collections give an item while they are warm, in the
    /// vocabulary of the mark; nil when they say nothing. The player asks
    /// it before the start notes the mark. A Gutenberg work takes its form
    /// from the kept stock, never from a guess.
    func startedForm(itemId: String) -> ProgressMark.StartedForm? {
        if itemId.hasPrefix(FreeCatalog.gutenbergPrefix) {
            return GutenbergMusic.startedForm(itemId: itemId, known: GutenbergMusic.known)
        }
        return archiveForm(itemId: itemId).map { $0 == .album ? .album : .work }
    }

    /// Session caches the rows fill (id → source object).
    private var librivoxBooks: [String: LibriVoxBook] = [:]
    private var jamendoTracks: [String: JamendoTrack] = [:]
    private var musopenRecordings: [String: MusopenCatalog.Recording] = [:]
    private var itemsById: [String: LibraryItem] = [:]

    /// The book behind an id, with its page and its rights, whether a row
    /// showed it or it was opened without one.
    private func note(_ book: LibriVoxBook, id: String) {
        librivoxBooks[id] = book
        if let page = book.url_librivox.flatMap({ URL(string: $0) }) { librivoxPages[id] = page }
        licences[id] = FreeCatalog.publicDomain
    }

    func remember(book: LibriVoxBook) -> LibraryItem {
        let id = FreeCatalog.librivoxPrefix + book.id
        note(book, id: id)
        // ONE normalization at the intake. Every surface shows it.
        let normalized = book.title.map { FreeCatalog.sourceTitle($0, itemId: id) }
        readingVersions[id] = normalized?.version
        let item = LibraryItem(
            id: id,
            media: LibraryItemMedia(
                metadata: LibraryItemMetadata(
                    title: FreeCatalog.shownTitle(normalized?.title, itemId: id),
                    authorName: FreeCatalog.authorLine(book.authors),
                    // Pass the genres THROUGH. They were
                    // decoded away for months while the axis waited for them.
                    narratorName: nil, seriesName: nil,
                    genres: book.genres?.compactMap(\.name),
                    publishedYear: nil, description: nil),
                duration: book.totaltimesecs.map(Double.init), chapters: nil, tracks: nil),
            addedAt: nil)
        itemsById[id] = item
        return item
    }

    /// The collections an item belongs to, per item id. Filled at every
    /// intake (search index and metadata endpoint alike): what an item IS must
    /// not depend on the row that showed it.
    private var itemCollections: [String: [String]] = [:]

    private func rememberCollections(_ collections: [String]?, forItemId id: String) {
        guard let collections, !collections.isEmpty else { return }
        let known = itemCollections.updateValue(collections, forKey: id)
        // An item whose collections say nothing about its form keeps the
        // surface's own default. A defensible choice, but never a silent one:
        // it is named here, once per item, with what the source did say.
        if known == nil, ArchiveItemForm.of(collections: collections) == nil {
            Logger.library.notice("CATALOG form unknown for \(LogId.of(id), privacy: .public) — collections \(collections.joined(separator: ","), privacy: .public); the surface keeps its default")
        }
    }

    /// Is the item one work in parts or an album of tracks? `nil` means the
    /// collections are not known yet. Before any fetch there is nothing to
    /// read, and the caller keeps its own default until the detail arrives.
    func archiveForm(itemId: String) -> ArchiveItemForm? {
        guard let collections = itemCollections[itemId] else { return nil }
        return ArchiveItemForm.of(collections: collections)
    }

    /// The source whose switch an archive.org item hangs on: LibriVox for a
    /// title of its collection, which archive.org only serves, otherwise the
    /// Internet Archive.
    func archiveSource(itemId: String) -> ExternalSource {
        CatalogIndexShelf.source(ofCollections: itemCollections[itemId] ?? []) == ExternalSources.librivox.key
            ? ExternalSources.librivox : ExternalSources.internetArchive
    }

    /// Is this item a radio-play series bundle (the class that gets
    /// a SHOW PAGE with an episode list instead of the detail sheet)?
    /// The question is whether the item has PARTS, not whether it lies in
    /// the radio-play collection: the callers want to know whether a parts
    /// list opens.
    func hasPartsList(itemId: String) -> Bool {
        guard let collections = itemCollections[itemId] else { return false }
        return ArchiveItemForm.hasParts(collections: collections)
    }

    /// Whether the item lies in a curated series collection (its parts are
    /// episodes); nil while its collections are not known.
    func isCuratedSeries(itemId: String) -> Bool? {
        itemCollections[itemId].map { FreeCatalog.archiveIsSeries(collections: $0) }
    }

    /// Stated licence per item id, for the detail sheet.
    private var licences: [String: String] = [:]
    /// Reading version per item id. A meta fact, never part
    /// of the title and never a dedupe (multiple readings are legitimate).
    private var readingVersions: [String: Int] = [:]

    func readingVersion(forItemId id: String) -> Int? { readingVersions[id] }

    /// A song of a release answers with the release's: the source states it
    /// there and nowhere on the file.
    func licence(forItemId id: String) -> String? { licences[id] ?? licences[CatalogSongID.album(of: id)] }

    /// A music work of the kept stock as a tile of the classical area: the
    /// composer as author, the performers as narrators (`GutenbergMusic`).
    /// The title stays a Gutenberg title; it opens and plays as every other.
    func remember(gutenbergMusic entry: CatalogStockEntry) -> LibraryItem? {
        guard entry.music == true else { return nil }
        let parts = GutenbergMusic.parts(authors: entry.creator)
        let item = LibraryItem(
            id: entry.id,
            media: LibraryItemMedia(
                metadata: LibraryItemMetadata(title: FreeCatalog.tileTitle(FreeCatalog.shownTitle(entry.title, itemId: entry.id)),
                                              authorName: parts.composer,
                                              narratorName: parts.performer, seriesName: nil,
                                              genres: nil, publishedYear: nil, description: nil),
                duration: nil, chapters: nil, tracks: nil),
            addedAt: nil)
        itemsById[entry.id] = item
        return item
    }

    /// A Gutenberg audiobook as a library item. Non-audiobooks
    /// (music examples inside scholarly texts) are filtered by path.
    /// `includingMusic`: search finds a music work too; every audiobook
    /// surface leaves out what the kept stock knows as music.
    func remember(gutenberg book: GutenbergClient.Book, includingMusic: Bool = false) -> LibraryItem? {
        guard includingMusic || !GutenbergMusic.known.contains(FreeCatalog.gutenbergPrefix + String(book.id)) else {
            return nil
        }
        guard let audio = book.formats?["audio/mpeg"],
              FreeCatalog.isGutenbergAudiobook(audio) else { return nil }
        let id = FreeCatalog.gutenbergPrefix + String(book.id)
        // gutendex's `formats` holds ONE address per type, so a reading in
        // three files arrives here as one of them. The address is not kept:
        // the work plays from its record like a stock title (`GutenbergWorks`),
        // one conversion for both ways in.
        // The cover rides along in `formats`. Measured at gutendex: 32 of 32
        // entries on page 1 carry an image/jpeg, and the urls answer 200
        // image/jpeg (no hotlink block).
        gutenbergCovers[id] = FreeCatalog.gutenbergCoverURL(formats: book.formats)
        // No rights capsule on a tile: the record states the rights per
        // work, and several say "Copyrighted". The title page shows what the
        // record says once it is opened.
        let item = LibraryItem(
            id: id,
            media: LibraryItemMedia(
                metadata: LibraryItemMetadata(
                    title: FreeCatalog.tileTitle(FreeCatalog.shownTitle(book.title, itemId: id)),
                    authorName: FreeCatalog.gutenbergAuthor(book.authors?.compactMap(\.name).first),
                    narratorName: nil, seriesName: nil,
                    genres: FreeCatalog.gutenbergGenres(book.subjects),
                    publishedYear: nil, description: nil),
                duration: nil, chapters: nil, tracks: nil),
            addedAt: nil)
        itemsById[id] = item
        return item
    }

    /// A work of the kept Gutenberg stock as a library item. The stock
    /// carries number, title, author and subjects, no sound: the files and
    /// their durations are resolved when the work is opened
    /// (`GutenbergWorks`), never for a row.
    private func remember(gutenbergStock doc: ArchivePopularDoc, id: String) -> LibraryItem {
        let item = LibraryItem(
            id: id,
            media: LibraryItemMedia(
                metadata: LibraryItemMetadata(
                    title: FreeCatalog.tileTitle(FreeCatalog.shownTitle(doc.title?.first, itemId: id)),
                    authorName: FreeCatalog.gutenbergAuthor(doc.creator?.first),
                    narratorName: nil, seriesName: nil,
                    genres: FreeCatalog.gutenbergGenres(doc.subject?.values),
                    publishedYear: nil, description: nil),
                duration: nil, chapters: nil, tracks: nil),
            addedAt: nil)
        itemsById[id] = item
        return item
    }

    private var gutenbergCovers: [String: URL] = [:]
    /// The original picture of an archive item, per identifier, for the
    /// large views; learnt wherever the item's files are read anyway, never
    /// asked for its own sake (`noteFiles`).
    private var archiveOriginalCovers: [String: URL] = [:]

    #if DEBUG
    /// Test seam: the session's learnt originals forgotten, as a restart
    /// leaves them.
    func testForgetOriginalCovers() { archiveOriginalCovers = [:] }
    #endif

    /// Keeps the original picture of an item whose files were just read.
    private func noteFiles(_ meta: ArchiveDecoder.MetadataResponse, identifier: String) {
        if let cover = FreeCatalog.archiveOriginalCover(identifier: identifier, files: meta.files ?? []) {
            archiveOriginalCovers[identifier] = cover
        }
    }
    /// The one resolver of Gutenberg works, owned here; a witness hands in its own.
    private let gutenbergWorks = GutenbergWorks()

    /// The rights line of an archive item, from a row or from its record.
    ///
    /// A recording whose US term has run out is public domain by LAW,
    /// not by uploader claim; the year is the recording year the index
    /// states. Computed from the current year, so the boundary moves by
    /// itself. It upgrades only the UNSTATED case: a stated licence is
    /// the source's own word and stays. The download gate is untouched,
    /// it keys on the stated licence URL alone.
    private func noteLicence(url: String?, year: String?, id: String) {
        if let licence = FreeCatalog.licenceLabel(url) { licences[id] = licence }
        if licences[id] == FreeCatalog.unstatedRights, let year = year.flatMap({ Int($0.prefix(4)) }),
           FreeCatalog.recordingIsPublicDomain(year: year, currentYear: Calendar.current.component(.year, from: Date())) {
            licences[id] = FreeCatalog.publicDomain
        }
    }

    func remember(popular doc: ArchivePopularDoc) -> LibraryItem? {
        guard let identifier = doc.identifier else { return nil }
        // A KNOWN-dead identifier never becomes a tile again. The
        // curated rows skip it and fill up. Search and direct navigation do
        // not read this list (same line as "not interested"): they answer
        // what the index holds, and a dead item there is honest.
        guard !DeadCatalogItems.isDead(identifier) else { return nil }
        // A kept Gutenberg stock hands its works over in the same document
        // shape, with `gut:<number>` as identifier. They are Gutenberg titles,
        // never archive items: under the archive prefix they asked archive.org
        // for `gut:5884` and never played.
        if identifier.hasPrefix(FreeCatalog.gutenbergPrefix) {
            return remember(gutenbergStock: doc, id: identifier)
        }
        let id = FreeCatalog.archivePrefix + identifier
        noteLicence(url: doc.licenseurl, year: doc.year?.first, id: id)
        // A row the service's catalog bars from the library is never kept,
        // whatever licence it states.
        // The bar holds until the index lifts it: a later answer of
        // archive.org (which says nothing about it) does not.
        // Each change is written once. A row of the index is an answer of
        // its source; while a held document waits for other sources it is
        // not written, it is written anew once the last one answered.
        // The row bars or lifts for its own source; a row whose collection
        // names no source bars for none known, and its lift says nothing
        // about whose bar it would be.
        if let load = doc.mayLoad {
            if let source = CatalogIndexShelf.source(ofCollections: doc.collection?.values ?? []) {
                indexAnswered(source: source, barred: load ? [] : [id], lifted: load ? [id] : [], whole: false)
            } else if !load, barsOfNoSource.insert(id).inserted {
                // The bars of no source grew: the next answer takes every
                // lift out of them again.
                noSourceSettled = false
                settleBars(added: [id])
                if heldSources.isEmpty { saveBars() }
            }
        }
        if indexBarred.contains(id) || heldByCaution(doc) {
            statedLicence.remove(id)
        } else if FreeCatalog.mayDownload(licenceURL: doc.licenseurl) {
            statedLicence.insert(id)
        }
        rememberCollections(doc.collection?.values, forItemId: id)
        let normalized = doc.title?.first.map { FreeCatalog.sourceTitle($0, itemId: id) }
        readingVersions[id] = normalized?.version
        let item = LibraryItem(
            id: id,
            media: LibraryItemMedia(
                metadata: LibraryItemMetadata(
                    // First entry leads (composer first); the
                    // detail sheet names everyone via the joined form.
                    title: FreeCatalog.shownTitle(normalized?.title, itemId: id),
                    // Same stored mojibake as the title, and more of it
                    // (30 titles against 514 creators, measured).
                    authorName: doc.creator?.first.map(FreeCatalog.repairedMojibake),
                    narratorName: nil,
                    // The recording year, where the index has one.
                    seriesName: nil, genres: doc.subject?.values,
                    publishedYear: doc.year?.first.map(LenientString.init),
                    description: nil),
                // The search index carries the runtime for most
                // items. The card's time line reads it from here.
                duration: FreeCatalog.runtimeSeconds(doc.runtime), chapters: nil, tracks: nil),
            addedAt: nil)
        itemsById[id] = item
        return item
    }

    func remember(track: JamendoTrack) -> LibraryItem? {
        guard let trackId = track.id else { return nil }
        let id = FreeCatalog.jamendoPrefix + trackId
        jamendoTracks[id] = track
        let names = Self.names(of: track)
        let item = LibraryItem(
            id: id,
            media: LibraryItemMedia(
                metadata: LibraryItemMetadata(
                    title: FreeCatalog.shownTitle(names.title, itemId: id),
                    authorName: names.artist,
                    narratorName: nil,
                    seriesName: nil, genres: nil, publishedYear: nil, description: nil),
                duration: track.duration.map(Double.init), chapters: nil, tracks: nil),
            addedAt: nil)
        itemsById[id] = item
        return item
    }

    /// Title and artist of a Jamendo track as text: Jamendo delivers names
    /// HTML-encoded, and the tile and the opened track read them here.
    private static func names(of track: JamendoTrack) -> (title: String?, artist: String?) {
        (track.name.map(htmlPlainText), track.artist_name.map(htmlPlainText))
    }

    /// A Musopen recording as a catalog title: composer, work and
    /// performer by the one rule (`MusopenOrder.parts`) from the artist
    /// field as text (`MusopenCatalog.artistText`) and the file's title, so
    /// the tile, the drawn cover, the page and the player name the same.
    /// The licence is the file's own.
    @discardableResult
    func remember(recording: MusopenCatalog.Recording) -> LibraryItem? {
        let id = recording.itemId
        musopenRecordings[id] = recording
        licences[id] = recording.licence.label
        let parts = MusopenOrder.parts(author: MusopenCatalog.artistText(recording.artistHTML, plain: htmlPlainText),
                                       title: FreeCatalog.shownTitle(recording.title, itemId: id))
        let item = LibraryItem(
            id: id,
            media: LibraryItemMedia(
                metadata: LibraryItemMetadata(
                    title: parts.work,
                    authorName: parts.composer,
                    narratorName: parts.performer,
                    seriesName: nil, genres: nil, publishedYear: nil, description: nil),
                duration: recording.duration, chapters: nil, tracks: nil),
            addedAt: nil)
        itemsById[id] = item
        return item
    }

    func libraryItem(forId id: String) -> LibraryItem? { itemsById[id] }

    /// The next movement of a Musopen recording's work among the
    /// recordings this run has read (`MusopenOrder.nextMovement`).
    func nextMovement(after id: String) -> LibraryItem? {
        guard MusopenCoverArt.applies(to: id) else { return nil }
        let recordings = itemsById.values.filter { MusopenCoverArt.applies(to: $0.id) }
        return MusopenOrder.nextMovement(after: id, in: recordings, id: \.id, title: \.title,
                                         composer: \.author, performer: { $0.media?.metadata?.narratorName })
    }
    func librivoxBook(forId id: String) -> LibriVoxBook? { librivoxBooks[id] }
    func jamendoTrack(forId id: String) -> JamendoTrack? { jamendoTracks[id] }

    /// The source page of a catalog item: the ToS-
    /// mandated backlink for Jamendo, and the honest provenance for the
    /// archive/LibriVox items. A music tile plays on tap and skips the
    /// title's page, so the player carries it. nil for anything that is not a
    /// catalog item. Every one, read from the source's data or built from
    /// it, goes through the link rule (`OpenableLink`).
    func sourceURL(forItemId id: String) -> URL? {
        OpenableLink.url(sourcePage(forItemId: id))
    }

    private func sourcePage(forItemId id: String) -> URL? {
        if id.hasPrefix(FreeCatalog.jamendoPrefix) {
            return jamendoTracks[id]?.shareurl.flatMap { URL(string: $0) }
        }
        if let identifier = FreeCatalog.archiveIdentifier(of: id) {
            return URL(string: "https://archive.org/details/\(FreeCatalog.encodedPathSegment(identifier))")
        }
        if id.hasPrefix(FreeCatalog.librivoxPrefix) {
            return librivoxPages[id]
        }
        if id.hasPrefix(FreeCatalog.gutenbergPrefix) {
            let bookId = String(id.dropFirst(FreeCatalog.gutenbergPrefix.count))
            return URL(string: "https://www.gutenberg.org/ebooks/\(bookId)")
        }
        if id.hasPrefix(MusopenCatalog.prefix) {
            return musopenRecordings[id]?.pageURL
        }
        return nil
    }

    /// The LibriVox catalogue page per remembered book (the API gives it).
    private var librivoxPages: [String: URL] = [:]

    // MARK: - AudioProvider

    func fetchLibraries() async throws -> [ABSLibrary] { [] }
    func fetchLibraryItems(libraryId: String) async throws -> [LibraryItem] { [] }

    /// Detail metadata STARTS from the remembered item
    /// and overrides only what the detail answer really knows better. Year and
    /// genres were each forgotten here once. With this, a field added on the
    /// remember side reaches the detail automatically, instead of being a
    /// change at four places that is missed at three.
    private func detailMetadata(itemId: String,
                                title: String?, authorName: String?,
                                description: String? = nil) -> LibraryItemMetadata {
        let known = itemsById[itemId]?.media?.metadata
        return LibraryItemMetadata(
            title: FreeCatalog.shownTitle(title ?? known?.title, itemId: itemId),
            authorName: authorName ?? known?.authorName,
            narratorName: known?.narratorName,
            seriesName: known?.seriesName,
            genres: known?.genres,
            // The files of a release state no year; a song takes its release's.
            publishedYear: known?.publishedYear
                ?? itemsById[CatalogSongID.album(of: itemId)]?.media?.metadata?.publishedYear,
            // The metadata API's description reaches the detail.
            description: description ?? known?.description)
    }

    /// Marks releases whose stored album position was already carried over.
    private static let migratedKey = "catalogSongPositionMigrated"

    /// Carries a stored album position over to the song it falls into. Runs
    /// once per release, changes nothing else, and never invents an entry.
    /// A release counts as done once its outcome is known: no position to carry,
    /// or the detail answered. A failed detail marks nothing, so the next
    /// open asks again; marked on a failure, one network error kept the
    /// song from ever getting its position. The position belongs to the
    /// account whose stock it was read from: when the stock changes hands
    /// while the detail loads, nothing is written and nothing is marked, so
    /// that account's next open asks again. `fetch`: the detail, a witness
    /// hands in its own.
    static func migrateAlbumPositionToSong(
        albumId: String,
        fetch: ((String) async throws -> LibraryItemDetail)? = nil
    ) async {
        guard !(AppStorageKeys.stringArray(migratedKey) ?? []).contains(albumId) else { return }
        let epoch = ListeningStore.ownerEpoch()
        guard let stored = ListeningStore.backup(albumId),
              stored.count >= 2, stored[0] > 0 else {
            markMigrated(albumId)
            return
        }
        let detail: LibraryItemDetail
        do {
            detail = try await (fetch ?? { try await shared.fetchAlbumDetail(albumId: $0) })(albumId)
        } catch {
            Logger.library.error("CATALOG album position not carried yet, detail failed for \(LogId.of(albumId), privacy: .public): \(FailureReason.of(error), privacy: .public)")
            return
        }
        guard ListeningStore.ownerEpoch() == epoch else {
            Logger.library.notice("CATALOG album position not carried, the stock changed hands meanwhile for \(LogId.of(albumId), privacy: .public)")
            return
        }
        defer { markMigrated(albumId) }
        guard let tracks = detail.media.tracks else { return }
        // The decision itself is pure and tested. Including against an
        // IMPORTED stock, which is what a new user starts with.
        let songIdFor = { (index: Int) in CatalogSongID.make(album: albumId, index: index) }
        guard let carried = CatalogPositionMigration.songEntry(
            albumPosition: stored, tracks: tracks,
            songAlreadyHasEntry: FreeCatalog.trackIndex(at: stored[0], tracks: tracks)
                .map { ListeningStore.hasStand(songIdFor($0)) } ?? false)
        else { return }
        ListeningStore.store(songIdFor(carried.index), entry: carried.entry, epoch: epoch)
        Logger.library.notice("CATALOG carried album position to song index \(carried.index) of \(LogId.of(albumId), privacy: .public)")
    }

    /// Marks one release, read at the moment of marking: another release
    /// marked while this one awaited its detail stays marked.
    private static func markMigrated(_ albumId: String) {
        var done = Set(AppStorageKeys.stringArray(migratedKey) ?? [])
        done.insert(albumId)
        AppStorageKeys.set(Array(done), for: migratedKey)
    }

    #if DEBUG
    /// Whether a release counts as migrated, and its mark taken back, for
    /// the witnesses.
    static func _isMigrated(_ albumId: String) -> Bool {
        (AppStorageKeys.stringArray(migratedKey) ?? []).contains(albumId)
    }
    static func _forgetMigrated(_ albumId: String) {
        AppStorageKeys.set((AppStorageKeys.stringArray(migratedKey) ?? []).filter { $0 != albumId }, for: migratedKey)
    }
    #endif

    /// The release itself, without the song shortcut. Used by the migration.
    private func fetchAlbumDetail(albumId: String) async throws -> LibraryItemDetail {
        let identifier = FreeCatalog.archiveIdentifier(of: albumId) ?? albumId
        let meta = try await ArchiveOrgClient.metadata(identifier: identifier)
        noteFiles(meta, identifier: identifier)
        let tracks = FreeCatalog.archiveTracks(identifier: identifier, files: meta.files ?? [])
        guard !tracks.isEmpty else { throw URLError(.resourceUnavailable) }
        return LibraryItemDetail(id: albumId,
                                 media: LibraryItemMedia(metadata: nil, duration: nil,
                                                         chapters: nil, tracks: tracks),
                                 userMediaProgress: nil)
    }

    /// One track of a release as an item of its own. Built from the release's
    /// files, so the song carries the title and performer the source states.
    /// Not the album's.
    private func songDetail(songId: String, album albumId: String,
                            index: Int) async throws -> LibraryItemDetail {
        let identifier = FreeCatalog.archiveIdentifier(of: albumId) ?? albumId
        let meta = try await ArchiveOrgClient.metadata(identifier: identifier)
        noteFiles(meta, identifier: identifier)
        guard let detail = songDetail(songId: songId, identifier: identifier, meta: meta, index: index) else {
            throw URLError(.resourceUnavailable)
        }
        return detail
    }

    /// Every track of a release as the song item it is (`CatalogSongID`), in
    /// order: a song the session already holds as it is, the others built
    /// from ONE metadata answer for the whole release. `missing` names the
    /// indices that built nothing (past the release's files, or no answer);
    /// the caller says them, a song never drops out silently. `metadata`:
    /// the answer, a witness hands in its own.
    func albumSongs(albumId: String, count: Int,
                    metadata: ((String) async throws -> ArchiveDecoder.MetadataResponse)? = nil)
        async -> (songs: [LibraryItem], missing: [Int]) {
        let identifier = FreeCatalog.archiveIdentifier(of: albumId) ?? albumId
        var meta: ArchiveDecoder.MetadataResponse?
        var asked = false
        var songs: [LibraryItem] = []
        var missing: [Int] = []
        for index in 0..<max(count, 0) {
            let songId = CatalogSongID.make(album: albumId, index: index)
            if let held = itemsById[songId], !(held.media?.tracks ?? []).isEmpty {
                songs.append(held)
                continue
            }
            if !asked {
                asked = true
                do {
                    meta = try await (metadata ?? { try await ArchiveOrgClient.metadata(identifier: $0) })(identifier)
                    if let meta { noteFiles(meta, identifier: identifier) }
                } catch {
                    Logger.library.error("CATALOG album songs, release answer failed for \(LogId.of(albumId), privacy: .public): \(FailureReason.of(error), privacy: .public)")
                }
            }
            if let meta, let detail = songDetail(songId: songId, identifier: identifier, meta: meta, index: index) {
                songs.append(LibraryItem(id: songId, media: detail.media, addedAt: nil))
            } else {
                missing.append(index)
            }
        }
        return (songs, missing)
    }

    /// Every song of a release whose count the caller does not know (a
    /// tile's long-press Shuffle): ONE metadata answer counts the tracks and
    /// builds the songs. A title that is no archive release asks nothing.
    /// Without an answer the songs the session already holds stand, from
    /// the first on; a release past the plausible track count is a bundle,
    /// not an album, and comes back empty so the caller plays the title.
    func releaseSongs(albumId: String,
                      metadata: ((String) async throws -> ArchiveDecoder.MetadataResponse)? = nil)
        async -> [LibraryItem] {
        guard let identifier = FreeCatalog.archiveIdentifier(of: albumId) else { return [] }
        let meta: ArchiveDecoder.MetadataResponse
        do {
            meta = try await (metadata ?? { try await ArchiveOrgClient.metadata(identifier: $0) })(identifier)
            noteFiles(meta, identifier: identifier)
        } catch {
            guard !error.isCancellation else { return [] }
            let held = heldSongs(albumId: albumId)
            Logger.library.error("CATALOG album songs, release answer failed for \(LogId.of(albumId), privacy: .public): \(FailureReason.of(error), privacy: .public), held=\(held.count)")
            return held
        }
        let files = FreeCatalog.preferredAudioFiles(meta.files ?? [])
        let count = FreeCatalog.archiveTracks(identifier: identifier, files: files).count
        let collections = meta.metadata?.collection?.values ?? []
        guard FreeCatalog.archiveTrackCountPlausible(count, collections: collections) else {
            Logger.library.notice("CATALOG album songs gate: \(LogId.of(identifier), privacy: .public) has \(count) tracks, plays as its title")
            return []
        }
        // The answer also leaves the release's form and detail, as the
        // detail fetch would, so the album page after a Shuffle knows them.
        do {
            _ = try await releaseDetail(itemId: albumId, identifier: identifier, meta: meta)
        } catch {
            Logger.library.notice("CATALOG album songs kept no detail for \(LogId.of(albumId), privacy: .public): \(FailureReason.of(error), privacy: .public)")
        }
        let answer = await albumSongs(albumId: albumId, count: count) { _ in meta }
        if let first = answer.missing.first {
            Logger.library.notice("CATALOG album songs missing=\(answer.missing.count) of=\(count) first=\(first)")
        }
        return answer.songs
    }

    /// The songs of a release the session holds, from the first on, up to
    /// the first it does not hold.
    private func heldSongs(albumId: String) -> [LibraryItem] {
        var songs: [LibraryItem] = []
        while let held = itemsById[CatalogSongID.make(album: albumId, index: songs.count)],
              !(held.media?.tracks ?? []).isEmpty {
            songs.append(held)
        }
        return songs
    }

    /// One song built from its release's metadata answer; nil past the end
    /// of the release's playable files.
    private func songDetail(songId: String, identifier: String,
                            meta: ArchiveDecoder.MetadataResponse, index: Int) -> LibraryItemDetail? {
        let files = FreeCatalog.preferredAudioFiles(meta.files ?? [])
            .sorted { FreeCatalog.orderKey($0) < FreeCatalog.orderKey($1) }
        guard index < files.count else { return nil }
        let tracks = FreeCatalog.archiveTracks(identifier: identifier, files: files)
        guard index < tracks.count else { return nil }
        let file = files[index]
        let track = tracks[index]
        // The song starts at zero. It is the whole item now, not a section.
        let single = ABSAudioTrack(index: 0, startOffset: 0, duration: track.duration,
                                   contentUrl: track.contentUrl, metadata: track.metadata)
        let performer = file.creator ?? meta.metadata?.creator?.joined
        let release = meta.metadata?.title?.first
            .map { FreeCatalog.sourceTitle($0, itemId: CatalogSongID.album(of: songId)).title }
        let songDetail = LibraryItemDetail(
            id: songId,
            media: LibraryItemMedia(
                metadata: detailMetadata(itemId: songId,
                                         title: FreeCatalog.trackTitle(file),
                                         authorName: performer,
                                         description: file.album ?? release),
                duration: track.duration, chapters: nil, tracks: [single]),
            userMediaProgress: nil)
        rememberResolved(songDetail)
        return songDetail
    }

    /// What a detail fetch resolved goes into the session cache. "not in
    /// memory" must not stay true one fetch after the answer arrived. This is
    /// what lets a queue or playlist row fill itself in on demand.
    /// It is also kept on the device (`CatalogKeptItems`). A remembered entry
    /// that names its title keeps its metadata (the intake normalizes it) and
    /// takes the detail's duration where it has none (`CatalogKeptItems.merged`).
    private func rememberResolved(_ detail: LibraryItemDetail) {
        let item = CatalogKeptItems.merged(known: itemsById[detail.id],
                                           resolved: LibraryItem(id: detail.id, media: detail.media, addedAt: nil))
        keep(item)
        itemsById[detail.id] = item
        keepCover(detail.id)
    }

    /// The covers of opened titles whose address stands in the source's
    /// answer alone, kept across restarts: a kept title is shown before
    /// anything of it is asked again. Jamendo's terms allow no store of its
    /// answers beside what the person opened, so an address of Jamendo goes
    /// with its title (`dropCovers`).
    private static let coverMemo = "catalogcover|"
    private var keptCovers: [String: String] = Artwork.Memo.answers(prefix: FreeCatalogProvider.coverMemo)
        .compactMapValues { answer -> String? in
            if case .found(let address) = answer { return address }
            return nil
        }

    private func keepCover(_ id: String) {
        guard id.hasPrefix(FreeCatalog.librivoxPrefix) || id.hasPrefix(FreeCatalog.jamendoPrefix) && kept.contains(where: { $0.id == id }),
              let address = coverURL(forItemId: id)?.absoluteString, keptCovers[id] != address else { return }
        keptCovers[id] = address
        Artwork.Memo.remember(Self.coverMemo + id, value: address, until: nil)
    }

    /// Lets go of the addresses of Jamendo titles no longer kept. While the
    /// document does not read, nothing says which those are.
    private func dropCovers() {
        guard !keptUnread else { return }
        let titles = Set(kept.map(\.id))
        for id in Array(keptCovers.keys) where id.hasPrefix(FreeCatalog.jamendoPrefix) && !titles.contains(id) {
            keptCovers[id] = nil
            Artwork.Memo.forget(Self.coverMemo + id)
        }
    }

    /// Keeps a resolved title on the device. Over a document that did not
    /// read in this run nothing is saved; once it reads, this run's titles
    /// go in front of what it holds.
    func keep(_ item: LibraryItem) {
        let next = CatalogKeptItems.adding(item, to: kept)
        guard next != kept else { return }
        kept = next
        keptThisRun = CatalogKeptItems.adding(item, to: keptThisRun)
        if keptUnread {
            guard !ablage.liesUnreadInPlace(Self.keptDocument) else {
                Logger.library.error("CATALOG kept items held: the document did not read in this run, nothing saved over it")
                return
            }
            keptUnread = false
            kept = keptThisRun.reversed().reduce(Self.readKept(ablage)) { CatalogKeptItems.adding($1, to: $0) }
            for entry in kept where itemsById[entry.id] == nil { itemsById[entry.id] = entry }
            Logger.library.notice("CATALOG kept items read late: \(self.kept.count) with \(self.keptThisRun.count) of this run")
        }
        dropCovers()
        let toSave = kept
        let previous = pendingSave
        pendingSave = Task { [ablage] in
            await previous?.value
            do {
                try await ablage.save(toSave, name: Self.keptDocument)
            } catch {
                Logger.library.error("CATALOG kept items not saved: \(FailureReason.of(error), privacy: .public)")
            }
        }
    }

    func fetchItemDetail(itemId: String) async throws -> LibraryItemDetail {
        if itemId.hasPrefix(FreeCatalog.librivoxPrefix) {
            // The ROW no longer carries the chapter list (95 % of the
            // old payload, 291 kB → 45 kB for 20 books). It is fetched HERE,
            // once, for the one book the user actually opened, and for a
            // book no row of this run showed (a chain's entry, a title
            // opened after a cold start). Metadata where it is needed
            // instead of on every tile.
            var found = librivoxBooks[itemId]
            if found?.sections?.isEmpty ?? true {
                let id = String(itemId.dropFirst(FreeCatalog.librivoxPrefix.count))
                if let full = try await fetchLibriVoxBook(id) {
                    found = full
                    note(full, id: itemId)
                }
            }
            guard let book = found else { throw URLError(.resourceUnavailable) }
            let tracks = FreeCatalog.tracks(from: book.sections)
            guard !tracks.isEmpty else { throw URLError(.resourceUnavailable) }
            let named = book.title.map { FreeCatalog.sourceTitle($0, itemId: itemId) }
            readingVersions[itemId] = named?.version
            let detail = LibraryItemDetail(
                id: itemId,
                media: LibraryItemMedia(
                    metadata: detailMetadata(itemId: itemId, title: named?.title,
                                             authorName: FreeCatalog.authorLine(book.authors)),
                    duration: book.totaltimesecs.map(Double.init), chapters: nil,
                    tracks: tracks),
                userMediaProgress: nil)
            rememberResolved(detail)
            return detail
        }
        if itemId.hasPrefix(FreeCatalog.archivePrefix) {
            // A song address resolves to a SINGLE-track item: its own title,
            // its own duration, and therefore its own position, its own place
            // in a playlist and its own "played".
            if let song = CatalogSongID.parse(itemId) {
                return try await songDetail(songId: itemId, album: song.album, index: song.index)
            }
            let identifier = FreeCatalog.archiveIdentifier(of: itemId) ?? itemId
            let meta = try await ArchiveOrgClient.metadata(identifier: identifier)
            noteFiles(meta, identifier: identifier)
            return try await releaseDetail(itemId: itemId, identifier: identifier, meta: meta)
        }
        if itemId.hasPrefix(FreeCatalog.jamendoPrefix) {
            // A track no row showed this session, named by a shared link:
            // asked once, live, while the source is on or the title is the person's own.
            let mayAsk = jamendoAllowed() || isOwn(itemId)
            if jamendoTracks[itemId] == nil, mayAsk,
               let fetched = try await fetchJamendoTrack(String(itemId.dropFirst(FreeCatalog.jamendoPrefix.count))) {
                _ = remember(track: fetched)
            }
            if jamendoTracks[itemId] == nil, !mayAsk { throw FreeCatalog.SourceSwitchedOff() }
            guard let track = jamendoTracks[itemId], let audio = track.audio, !audio.isEmpty else {
                throw URLError(.resourceUnavailable)
            }
            let names = Self.names(of: track)
            let detail = LibraryItemDetail(
                id: itemId,
                media: LibraryItemMedia(
                    metadata: detailMetadata(itemId: itemId, title: names.title,
                                             authorName: names.artist),
                    duration: track.duration.map(Double.init), chapters: nil,
                    tracks: [ABSAudioTrack(index: 0, startOffset: 0,
                                           duration: track.duration.map(Double.init),
                                           contentUrl: audio,
                                           metadata: ABSFileMetadata(size: nil, title: names.title))]),
                userMediaProgress: nil)
            rememberResolved(detail)
            return detail
        }
        if itemId.hasPrefix(FreeCatalog.gutenbergPrefix) {
            return try await gutenbergDetail(itemId: itemId)
        }
        if let pageId = MusopenCatalog.pageId(of: itemId) {
            return try await musopenDetail(itemId: itemId, pageId: pageId)
        }
        throw URLError(.resourceUnavailable)
    }

    /// An archive release from its metadata answer: its collections, its
    /// tracks behind the plausibility gate, and the detail kept for the
    /// session. The detail fetch and the tile's Shuffle (`releaseSongs`)
    /// take in the same answer, so one answer leaves the same knowledge.
    private func releaseDetail(itemId: String, identifier: String,
                               meta: ArchiveDecoder.MetadataResponse) async throws -> LibraryItemDetail {
        // This endpoint answers for every item, including one that no row
        // ever showed. So the form is known here even on a cold start.
        rememberCollections(meta.metadata?.collection?.values, forItemId: itemId)
        // An item no row showed states its rights here.
        if licences[itemId] == nil {
            noteLicence(url: meta.metadata?.licenseurl?.first, year: meta.metadata?.year?.first, id: itemId)
        }
        let collections = itemCollections[itemId] ?? []
        // A position stored before tracks had addresses points at the whole
        // release. It is carried over to the song it falls into, once, and
        // the album entry stays untouched. Nobody loses where they were.
        // Only an ALBUM is carried over: for a work the single position IS
        // the truth, and splitting it into per-track marks would lose it.
        if ArchiveItemForm.of(collections: collections) == .album {
            await Self.migrateAlbumPositionToSong(albumId: itemId)
        }
        let tracks = FreeCatalog.archiveTracks(identifier: identifier, files: meta.files ?? [])
        guard !tracks.isEmpty else { throw URLError(.resourceUnavailable) }
        // Plausibility gate. A collection bundle with
        // hundreds of parts is not a book; named in the log, never mute.
        // A CURATED series collection passes the higher bound.
        // There the bundle is the unit, not an accident. Read from the
        // item's own collections, so a bundle reached by deep link or from
        // a playlist is no longer dropped for being too long.
        guard FreeCatalog.archiveTrackCountPlausible(tracks.count, collections: collections) else {
            Logger.library.notice("FREECAT gate: \(LogId.of(identifier), privacy: .public) dropped — \(tracks.count) tracks (collection bundle)")
            throw URLError(.resourceUnavailable)
        }
        let total = tracks.compactMap(\.duration).reduce(0, +)
        let named = meta.metadata?.title?.first.map { FreeCatalog.sourceTitle($0, itemId: itemId) }
        if let named { readingVersions[itemId] = named.version }
        let detail = LibraryItemDetail(
            id: itemId,
            media: LibraryItemMedia(
                // The hand-rescued title fallback is covered by the helper.
                metadata: detailMetadata(itemId: itemId,
                                         title: named?.title,
                                         authorName: meta.metadata?.creator?.joined.map(FreeCatalog.repairedMojibake),
                                         description: meta.metadata?.description?.joined),
                duration: total > 0 ? total : nil, chapters: nil, tracks: tracks),
            userMediaProgress: nil)
        rememberResolved(detail)
        return detail
    }

    /// A Musopen recording plays as one track from its MP3. One no row
    /// showed this run (kept, linked) is asked once by its page id, while
    /// the source is on or the recording is the person's own; a file that is
    /// gone or no longer passes the licence rule does not open.
    private func musopenDetail(itemId: String, pageId: Int) async throws -> LibraryItemDetail {
        let mayAsk = musopenAllowed() || isOwn(itemId)
        if musopenRecordings[itemId] == nil, mayAsk,
           let fetched = try await fetchMusopenRecording(pageId), fetched.itemId == itemId {
            remember(recording: fetched)
        }
        if musopenRecordings[itemId] == nil, !mayAsk { throw FreeCatalog.SourceSwitchedOff() }
        guard let recording = musopenRecordings[itemId] else { throw URLError(.resourceUnavailable) }
        let detail = LibraryItemDetail(
            id: itemId,
            media: LibraryItemMedia(
                // The work and the composer as the one rule named them
                // (`remember(recording:)`), not the file's raw title.
                metadata: detailMetadata(itemId: itemId, title: libraryItem(forId: itemId)?.title ?? recording.title,
                                         authorName: libraryItem(forId: itemId)?.author),
                duration: recording.duration, chapters: nil,
                tracks: [ABSAudioTrack(index: 0, startOffset: 0, duration: recording.duration,
                                       contentUrl: recording.audioURL.absoluteString,
                                       metadata: ABSFileMetadata(size: nil, title: recording.title))]),
            userMediaProgress: nil)
        rememberResolved(detail)
        return detail
    }

    /// A Gutenberg work from its record: every file of the reading as a
    /// track, placed by the durations before it, whether the tile came from
    /// gutendex or from the kept stock, and on a cold start from the number
    /// alone. A work without a sound file is gone; one whose part cannot be
    /// read says so rather than resuming in the wrong file.
    func gutenbergDetail(itemId: String, works: GutenbergWorks? = nil) async throws -> LibraryItemDetail {
        if let works { gutenbergWorksOf[itemId] = works }
        let works = works ?? gutenbergWorksOf[itemId] ?? gutenbergWorks
        // A start at the beginning may answer before every duration is read;
        // a start inside the book waits for all (a stand counts seconds over
        // every part before it).
        let atBeginning = (ListeningStore.position(itemId) ?? 0) < 1
        guard let number = Int(itemId.dropFirst(FreeCatalog.gutenbergPrefix.count)),
              let started = try await works.start(number: number, atBeginning: atBeginning) else {
            throw URLError(.resourceUnavailable)
        }
        let work = started.work
        gutenbergEstimated[itemId] = started.estimated.isEmpty ? nil : started.estimated
        gutenbergEstimatedBy[itemId] = started.estimated.isEmpty ? nil : works
        let tracks = try work.tracks()
        // The rights line comes from the record, verbatim reading.
        licences[itemId] = FreeCatalog.gutenbergRightsLabel(work.rights)
        if FreeCatalog.gutenbergIsPublicDomain(work.rights) { gutenbergPublicDomain.insert(itemId) }
        let detail = LibraryItemDetail(
            id: itemId,
            media: LibraryItemMedia(
                metadata: detailMetadata(itemId: itemId, title: work.title,
                                         authorName: FreeCatalog.gutenbergAuthor(work.author)),
                duration: work.totalSeconds, chapters: nil, tracks: tracks),
            userMediaProgress: nil)
        rememberResolved(detail)
        return detail
    }

    func coverURL(forItemId itemId: String) -> URL? {
        if MusopenCoverArt.applies(to: itemId) {
            // A recording has no picture; its cover is drawn from its title
            // and composer, at an address every surface loads (`DrawnCover`).
            guard let meta = itemsById[itemId]?.media?.metadata else { return nil }
            return DrawnCover.url(title: meta.title ?? "", composer: meta.authorName)
        }
        if itemId.hasPrefix(FreeCatalog.librivoxPrefix) {
            guard let identifier = FreeCatalog.iarchiveIdentifier(from: librivoxBooks[itemId]?.url_iarchive)
            else { return keptCovers[itemId].flatMap { URL(string: $0) } }
            return FreeCatalog.archiveCoverURL(identifier: identifier)
        }
        if let identifier = FreeCatalog.archiveIdentifier(of: itemId) {
            return FreeCatalog.archiveCoverURL(identifier: identifier)
        }
        if itemId.hasPrefix(FreeCatalog.jamendoPrefix) {
            return (jamendoTracks[itemId]?.image ?? keptCovers[itemId]).flatMap { URL(string: $0) }
        }
        if itemId.hasPrefix(FreeCatalog.gutenbergPrefix) {
            // gutendex names the cover; a stock title and a cold start have
            // only the number, and the record names the same address.
            return gutenbergCovers[itemId] ?? FreeCatalog.gutenbergCoverURL(
                number: String(itemId.dropFirst(FreeCatalog.gutenbergPrefix.count)))
        }
        return nil
    }

    /// The cover of a large view: an archive item's original picture once
    /// its files were read (`noteFiles`), else the larger form of the grid
    /// cover where its source keeps one (`CoverAddressHistory`).
    func largeCoverURL(forItemId itemId: String) -> URL? {
        if let identifier = archiveIdentifier(forItemId: itemId), let original = archiveOriginalCovers[identifier] {
            return original
        }
        return CoverAddressHistory.large(coverURL(forItemId: itemId))
    }

    /// The archive.org item behind a catalogue id: a release or a song of it,
    /// or the archive copy of a LibriVox book.
    private func archiveIdentifier(forItemId itemId: String) -> String? {
        if itemId.hasPrefix(FreeCatalog.librivoxPrefix) {
            return FreeCatalog.iarchiveIdentifier(from: librivoxBooks[itemId]?.url_iarchive)
        }
        return FreeCatalog.archiveIdentifier(of: itemId)
    }

    func streamURL(forContentPath contentPath: String) -> URL? { URL(string: contentPath) }

    // MARK: - ProgressSyncAPI (local-only: no server truth to sync)

    func fetchAllProgress() async throws -> [String: BookProgress] { [:] }
    func updateProgress(itemId: String, currentTime: Double, duration: Double, isFinished: Bool) async throws {}

    // No bookmark capability. The empty contract shape (capability-gated).
    func fetchBookmarks(itemId: String) async throws -> [ABSBookmark] { [] }
    func createBookmark(itemId: String, time: Double, title: String) async throws {}
    func deleteBookmark(itemId: String, time: Double) async throws {}
}
