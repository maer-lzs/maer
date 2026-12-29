// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import SwiftUI
import Combine
import OSLog

/// Album (or playlist) detail: cover header + track list. Tapping a track plays
/// the whole album from that song (album = one multi-track item, songs are
/// chapters). Works for both `sub:album:` and `sub:playlist:` items.
/// Every server question on this page goes to `AppSession.musicProvider`,
/// never to a concrete server. Three of them did anyway: both album
/// downloads and shuffle asked Subsonic by name while the other fifteen
/// asked the configured provider. With a Jellyfin music source those three
/// reached past it, because `musicProvider` returns Jellyfin as soon as it
/// is the only active music source.
struct MusicAlbumView: View {
    @Environment(\.itemRouter) private var router
    /// The music source OF THIS ITEM. Sixteen lines asked
    /// `music` instead, which answers for the
    /// device and not for the title: this page is also reached from the full
    /// player, so a playing `jf:` album could open while the configured
    /// answer was Subsonic, and every question about it went to a server
    /// that never heard of the id.
    private var music: any MusicProvider { AppSession.shared.musicProvider(for: item.id) }
    /// The global Up-Next queue the track menu adds to.
    private let playQueue = PlayQueue.shared
    let item: LibraryItem
    @ObservedObject var playerCoordinator: PlayerCoordinator

    @State private var detail: LibraryItemDetail?
    /// How the detail load ended when it did not succeed. The loading
    /// state is never an end state: a failure names itself and offers the
    /// honest next step (retry, or for an item the source withdrew, the
    /// EXPLICIT removal from Listen Again; never a silent delete).
    enum LoadFailure { case transport(reason: String), gone, empty, offline, sourceOff }
    @State private var loadFailure: LoadFailure?
    @State private var starred = false
    /// Whether the server said it; without that `starred` is a guess.
    @State private var starredRead = false
    /// A change of the favourite is on its way; the next one waits for it.
    @State private var starring = false
    /// Album notes/description from getAlbumInfo2 (expandable).
    @State private var albumNotes: String?
    @State private var notesExpanded = false
    /// High-res front cover from the Cover Art Archive (via release MBID).
    @State private var highResCover: UIImage?
    /// Flip re-runs the load task. Off drops the CAA image
    /// IMMEDIATELY (server cover shows), cached files stay for re-enable.
    @AppStorage(AppStorageKeys.musicHighResCovers) private var hiResCovers = true
    /// Playlist header shows the 2×2 mosaic (same component as the cards),
    /// not a single server cover. Up to four distinct album covers.
    @State private var mosaicCoverURLs: [URL] = []
    /// The name a rename on this page gave; the route still carries the old.
    @State private var renamedTitle: String?

    private var tracks: [ABSChapter] { detail.map { Self.trackList(of: $0).chapters } ?? [] }

    /// The track list of a detail, pure: the chapters when the source
    /// states them (a server album), else one chapter per audio track
    /// (a catalogue release carries its songs as tracks and states no
    /// chapters; reading only the chapters left every netlabel album on
    /// "Loading" although the answer had arrived). `source` names which
    /// one, for the log.
    nonisolated static func trackList(of detail: LibraryItemDetail) -> (chapters: [ABSChapter], source: String) {
        if let chapters = detail.media.chapters, !chapters.isEmpty { return (chapters, "chapters") }
        let audio = detail.media.tracks ?? []
        guard !audio.isEmpty else { return ([], "none") }
        let duration = detail.media.duration ?? audio.compactMap(\.duration).reduce(0, +)
        return (ChapterModel.trackChapters(audio, duration: duration, isMusic: true), "tracks")
    }
    /// What the page says when the source answered with no track. A
    /// playlist that holds none is empty, not broken: it says so, without a
    /// retry. An album that names no audio track keeps the source's wording
    /// and its retry.
    /// Each wording is its own initializer call: string extraction reads a
    /// literal only there, and a second branch of a conditional slips past
    /// it, which left the album's wording stale in the catalog.
    nonisolated static func emptyWording(isPlaylist: Bool) -> (sentence: LocalizedStringResource, offersRetry: Bool) {
        if isPlaylist {
            return (LocalizedStringResource("This playlist has no tracks yet."), false)
        }
        return (LocalizedStringResource("The source answered without any audio track for this item."), true)
    }
    /// Bars per track index by play count (pure, tested); all zero hides
    /// every bar. Reads the provider's per-detail cache. Plain read.
    private var popularity: [Int] {
        guard detail != nil else { return [] }
        return MusicPopularity.bars(playCounts: music.trackPlayCounts(forItemId: item.id))
    }
    /// The audio track of a row: a music entry has one per song, in the
    /// order of the rows.
    private func audioTrack(_ index: Int) -> ABSAudioTrack? {
        guard let audio = detail?.media.tracks, audio.indices.contains(index) else { return nil }
        return audio[index]
    }
    /// The song's own cover in a playlist row, from the cover-art id the
    /// server states for it; without one the row shows the music symbol.
    private func songCoverURL(_ index: Int) -> URL? {
        audioTrack(index)?.metadata?.coverArt.flatMap { music.coverURL(coverArtId: $0) }
    }
    /// The artist under a row's title: every song's in a playlist; in an
    /// album only a song's that is not the album's (`TrackRowArtist`).
    private func rowArtist(_ index: Int) -> String? {
        let song = audioTrack(index)?.metadata?.artist
        if isPlaylist { return song }
        return TrackRowArtist.inAlbum(song: song, album: detail?.media.metadata?.authorName ?? item.author)
    }
    /// The song's own item id, for the playing mark of a song started on
    /// its own; nil off a music server, where the track is no song id.
    private func songItemId(_ index: Int) -> String? {
        guard MusicSourceRule.isServerMusic(item.id), let song = audioTrack(index)?.contentUrl else { return nil }
        return music.itemId(songId: song)
    }
    /// The song of a row for the queue or a playlist: as the server names
    /// it, else as the detail on this device does, so a downloaded album
    /// offers its songs without the server. When neither names it, the
    /// player's channel says so.
    private func trackEntry(_ index: Int) async -> String? {
        if let songId = await music.songId(forItemId: item.id, trackIndex: index) { return music.itemId(songId: songId) }
        if let held = songItemId(index) { return held }
        ShufflePlayButton.sayEmpty(.unavailable, isOnline: isOnline, coordinator: playerCoordinator)
        return nil
    }
    // Playlist basics: rename/delete with confirmation; server truth = reload.
    @State private var showRename = false
    @State private var renameText = ""
    @State private var showDeleteConfirm = false
    /// A change the server did not take (`actionFailedAlert`).
    @State private var actionRefusal: ActionRefusal?
    @Environment(\.dismiss) private var dismissView
    @Environment(\.isOnline) private var isOnline
    /// Albums can be starred; playlists cannot.
    private var isAlbum: Bool { music.kind(of: item.id) == .album }
    /// Playlists get the mosaic header; albums keep their single cover.
    private var isPlaylist: Bool { music.kind(of: item.id) == .playlist }

    var body: some View {
        // In a wide window the header stands beside the tracks, divided at
        // the fold (`DetailListColumns`).
        DetailListColumns {
            header
        } rows: {
            if !tracks.isEmpty {
                // The bars once per drawing; each row read them twice.
                let bars = popularity
                Section {
                    ForEach(Array(tracks.enumerated()), id: \.element.id) { index, track in
                        Button {
                            Task { await play(fromTrackAt: track.start) }
                        } label: {
                            // A playlist row shows the song's cover and
                            // artist; an album row its number, and the
                            // artist only where it is not the album's.
                            TrackRowLabel(lead: isPlaylist ? .cover(songCoverURL(index), placeholder: "music.note")
                                                           : .number(index + 1),
                                          title: track.title,
                                          artist: rowArtist(index),
                                          duration: Self.duration(track.end - track.start),
                                          playing: TrackPlaying.Row(entryId: item.id, start: track.start,
                                                                    ownId: songItemId(index)),
                                          coordinator: playerCoordinator,
                                          bars: bars.indices.contains(index) ? bars[index] : 0)
                        }
                        .buttonStyle(.plain)
                        // Playlist basics: remove THIS row (index-precise.
                        // A duplicated song removes only this position).
                        .swipeActions(edge: .trailing) {
                            if isPlaylist {
                                Button(role: .destructive) {
                                    Task {
                                        if let refusal = await Self.remove(trackAt: index, from: item.id, on: music) { actionRefusal = refusal }
                                        await loadDetail()
                                        await loadMosaic()
                                    }
                                } label: { Label("Remove from Playlist", systemImage: "minus.circle") }
                            }
                        }
                        // Song long-press. Play from here + album download
                        // (music downloads are per album).
                        .contextMenu {
                            Button {
                                Task { await play(fromTrackAt: track.start) }
                            } label: { Label("Play from Here", systemImage: "play.fill") }
                            // Single songs join the global Up-Next queue.
                            // Same actions as book/podcast/album menus.
                            Button {
                                Task {
                                    if let entry = await trackEntry(index) { playQueue.playNext(entry) }
                                }
                            } label: { Label("Play Next", systemImage: "text.insert") }
                            Button {
                                Task {
                                    if let entry = await trackEntry(index) { playQueue.playLast(entry) }
                                }
                            } label: { Label("Play Last", systemImage: "text.append") }
                            // The track's own address is only known after the
                            // server answered. The shared action takes a
                            // resolver so this row needs no second copy.
                            AddToPlaylistButton(itemId: item.id) {
                                guard let entry = await trackEntry(index) else { return ([], [:]) }
                                return ([entry], [entry: track.title])
                            }
                            AlbumDownloadMenuItems(itemId: item.id, detail: detail,
                                                   provider: detail.map { router.provider($0.id) },
                                                   isOnline: isOnline)
                        }
                    }
                }
            } else if let failure = loadFailure {
                switch failure {
                case .gone:
                    // Measured (metadata answers error/404), not guessed: the
                    // source withdrew the item. The mark also keeps it out of
                    // the curated rows (the existing dead-items ladder).
                    EmptyStateView("No longer available at the source", systemImage: "music.note",
                                   description: Text("The source has withdrawn this item. Your listening mark stays until you remove it.")) {
                        Button(role: .destructive) {
                            // The user's explicit click, never silent: the
                            // ONE legitimate removal (the item itself is
                            // gone, so its state has nothing left to belong
                            // to), and Listen Again lets go of the tile.
                            ListeningStore.forgetUserDeleted(item.id)
                        } label: {
                            Text("Remove from Listen Again")
                        }
                        .accessibilityIdentifier("album-remove-from-listen-again")
                    }
                case .transport(let reason):
                    // The reason in plain words (`FreeCatalog.failureReason`),
                    // with the code the source reported; the measured form in
                    // the log. The title already says it failed; the sentence
                    // says only why. An empty reason has no error behind it
                    // (a question that ended unasked), so no code either.
                    LoadFailedView(form: .page(title: Text("Couldn't load tracks"), systemImage: "music.note"),
                                   sentence: reason.isEmpty ? Text("The source did not answer.") : Text(verbatim: reason)) {
                        Task { await loadDetail() }
                    }
                case .sourceOff:
                    Self.sourceOffPage
                        .asksAgain(whenOn: ExternalSources.catalog(ofItemId: item.id)) { Task { await loadDetail() } }
                case .offline:
                    // No network and nothing downloaded: said as such, never
                    // as a transport error (flight mode otherwise reads as a
                    // broken connection).
                    EmptyStateView("Not available offline", systemImage: "icloud.slash",
                                   description: Text("Its tracks load once this device is online again. Download it to have it offline.")) {
                        RetryPill { Task { await loadDetail() } }
                    }
                case .empty:
                    // The source answered, and named no track: an end
                    // state of its own, never the loading state, and never
                    // the failure, which only a load that threw shows.
                    let wording = Self.emptyWording(isPlaylist: isPlaylist)
                    EmptyStateView("No tracks", systemImage: "music.note", description: Text(wording.sentence)) {
                        if wording.offersRetry {
                            RetryPill { Task { await loadDetail() } }
                        }
                    }
                }
            } else {
                WorkingLine("Loading…")
            }
            // Album notes (best-effort from getAlbumInfo2). Expandable.
            if let albumNotes {
                Section {
                    Text(albumNotes)
                        .font(.subheadline)
                        .foregroundStyle(.groundGrey)
                        .lineLimit(notesExpanded ? nil : 4)
                        .onTapGesture { withAnimation { notesExpanded.toggle() } }
                        .listRowSeparator(.hidden)
                }
            }
        }
        .untitledDetailPage()
        .coverGround(isPlaylist ? .mosaic(mosaicCoverURLs, id: item.id) : .cover(router.coverURL(item.id)))
        // Download, favorite and the playlist's own actions stand in the
        // page's one menu.
        .pageActions(isPlaylist ? "playlist-actions" : "album-actions",
                     shown: isAlbum || isPlaylist || detail != nil) {
            AlbumDownloadMenuItems(itemId: item.id, detail: detail,
                                   provider: detail.map { router.provider($0.id) },
                                   isOnline: isOnline)
            if isAlbum {
                Button {
                    // The entry names the state it changes; a server that
                    // does not take the change turns it back and says so.
                    // One change at a time: a second one could read the
                    // state before the first and send nothing.
                    guard !starring else { return }
                    let target = !starred
                    starred = target
                    starring = true
                    Task {
                        defer { starring = false }
                        // A state that was not read is asked for first: an
                        // album that is a favourite already is not set again.
                        if !starredRead, await music.isStarred(itemId: item.id) == target {
                            starredRead = true
                            return
                        }
                        if let refusal = await ActionRefusal.of("favorite", logger: .music, {
                            try await music.setStar(itemId: item.id, starred: target)
                        }) {
                            starred = !target
                            actionRefusal = refusal
                        } else {
                            starredRead = true
                        }
                    }
                } label: {
                    if starred {
                        Label("Remove Favorite", systemImage: "heart.slash")
                    } else {
                        Label("Add Favorite", systemImage: "heart")
                    }
                }
                .disabled(starring)
            }
            if isPlaylist {
                Button {
                    renameText = PlaylistNaming.shown(renamed: renamedTitle, opened: item.title)
                    showRename = true
                } label: { Label("Rename Playlist", systemImage: "pencil") }
                Button(role: .destructive) {
                    showDeleteConfirm = true
                } label: { Label("Delete Playlist", systemImage: "trash") }
            }
        }
        .alert("Rename Playlist", isPresented: $showRename) {
            TextField("Name", text: $renameText)
            Button("Rename") {
                guard let name = PlaylistNaming.name(typed: renameText) else { return }
                Task {
                    if let refusal = await ActionRefusal.of("playlist rename", logger: .music, {
                        try await music.renamePlaylist(itemId: item.id, newName: name)
                    }) {
                        actionRefusal = refusal
                    } else {
                        renamedTitle = name
                    }
                    await loadDetail()
                    // Server truth: the tab's playlist row re-reads the list.
                    music.librarySynced.send()
                }
            }
            .disabled(PlaylistNaming.name(typed: renameText) == nil)
            Button("Cancel", role: .cancel) {}
        }
        .asksBeforeDeletingPlaylist(isPresented: $showDeleteConfirm) {
            Task {
                let refusal = await ActionRefusal.of("playlist delete", logger: .music) {
                    try await music.deletePlaylist(itemId: item.id)
                }
                music.librarySynced.send()
                // The page closes only on a deleted list; a refused delete
                // leaves it standing and says so.
                if let refusal { actionRefusal = refusal } else { dismissView() }
            }
        }
        .actionFailedAlert($actionRefusal)
        .task(id: "\(item.id)-\(hiResCovers)") {
            if !hiResCovers { highResCover = nil }
            await loadDetail()
            if isPlaylist { await loadMosaic() }
            if isAlbum {
                let isStarred = await music.isStarred(itemId: item.id)
                guard !Task.isCancelled else { return }
                // Favourites that were not read leave the page as it is.
                if let isStarred {
                    starred = isStarred
                    starredRead = true
                }
                // Notes + (via release MBID) a high-res cover. Both
                // best-effort, on demand only.
                let info = await music.albumInfo(itemId: item.id)
                guard !Task.isCancelled else { return }
                albumNotes = htmlPlainTextOrNil(info?.notes)
                if let mbid = info?.musicBrainzId, !mbid.isEmpty {
                    let cover = await CoverArtArchive.shared.frontCover(mbid: mbid)
                    guard !Task.isCancelled else { return }
                    highResCover = cover
                }
            }
        }
    }

    /// Year and genre where the server names them, and the server's name
    /// while two music servers are active.
    var metaLine: String {
        let facts = DetailFacts.media(entry: item, detail: detail)?.metadata
        return [facts?.publishedYear?.value, facts?.genres?.first, router.sourceLabel(item.id)]
            .compactMap { $0 }.joined(separator: " · ")
    }

    private var header: some View {
        DetailHeader(title: PlaylistNaming.shown(renamed: renamedTitle, opened: item.title)) { side in
            Group {
                // A playlist shows the mosaic. The same component as the
                // cards/rows, not the server's single playlist cover; it is
                // square by itself.
                if isPlaylist {
                    PlaylistArtwork(playlistID: item.id, coverURLs: mosaicCoverURLs)
                } else if let highResCover {
                    // Prefer the high-res Cover Art Archive front when loaded.
                    Image(uiImage: highResCover)
                        .resizable().aspectRatio(1, contentMode: .fit)
                } else {
                    // The page is a large view: an archive release shows its
                    // original picture once its files were read.
                    CachedAsyncImage(
                        url: router.largeCoverURL(item.id),
                        useThumbnail: true, thumbnailMaxPixel: 600
                    ) { image in
                        image.resizable().aspectRatio(1, contentMode: .fit)
                    } placeholder: {
                        RoundedRectangle(cornerRadius: 12).fill(.quaternary)
                            .aspectRatio(1, contentMode: .fit)
                            .overlay(Image(systemName: "music.note").font(.largeTitle).foregroundStyle(.secondary))
                    }
                }
            }
            .frame(maxWidth: side ?? 240)
            .coverCard()
            // The cover's long press downloads or deletes the album or the
            // server playlist, with the track rows' own entries.
            .contextMenu {
                AlbumDownloadMenuItems(itemId: item.id, detail: detail,
                                       provider: detail.map { router.provider($0.id) },
                                       isOnline: isOnline)
            }
        } lines: {
            if let artist = item.author {
                Text(artist).foregroundStyle(.groundGrey)
            }
            if !metaLine.isEmpty {
                Text(metaLine).font(.caption).foregroundStyle(.groundGrey)
            }
            // What the menu changes, seen in the head (`DetailStates`).
            AlbumHeadStates(itemId: item.id, favorite: isAlbum && starred)
        } actions: {
            HStack(spacing: 12) {
                playButton
                // Shuffle this album/playlist. Same button/component as the
                // music-tab root, icon style beside the primary play control.
                ShufflePlayButton(playerCoordinator: playerCoordinator, style: .icon) {
                    await CollectionSongs.serverPool(item.id)
                }
                .font(.title3)
                .disabled(tracks.isEmpty)
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
    }

    /// The head's main button (`DetailMainButton`); it flips Play↔Pause while
    /// THIS album is the active session. Like the book detail button (see
    /// `ActivePlayButton`) the active case lives in a subview that observes
    /// the view model directly, since the coordinator only republishes when
    /// `viewModel` is re-set, not on play/pause within it.
    @ViewBuilder
    private var playButton: some View {
        if let vm = playerCoordinator.viewModel, playerCoordinator.activeItem?.id == item.id {
            ActiveAlbumPlayButton(viewModel: vm)
                .disabled(tracks.isEmpty)
        } else {
            DetailMainButton(title: String(localized: "Play"), systemImage: "play.fill") {
                Task { await playerCoordinator.open(item: item) }
            }
            .disabled(tracks.isEmpty)
        }
    }

    /// Same mosaic path as the cards. No second artwork builder.
    private func loadMosaic() async {
        let ids = await music.playlistMosaicCoverIDs(forItemId: item.id)
        guard !Task.isCancelled else { return }
        mosaicCoverURLs = ids.compactMap { music.coverURL(coverArtId: $0) }
    }

    /// The last removal of a title on this page, by playlist, until an answer
    /// with titles follows it: an empty answer is then the truth, also over a
    /// download. How many titles were left is not asked, because two taken
    /// off quickly both see the count of before.
    private(set) static var removedHere: [String: UUID] = [:]

    /// Takes one title off the playlist on its server. The lists that show
    /// the playlist read it again, after a refusal too.
    static func remove(trackAt index: Int, from itemId: String, on music: any MusicProvider) async -> ActionRefusal? {
        let refusal = await ActionRefusal.of("playlist remove song", logger: .music) {
            try await music.removeSongs(at: [index], fromPlaylistItemId: itemId)
        }
        if refusal == nil { removedHere[itemId] = UUID() }
        music.librarySynced.send()
        return refusal
    }

    /// An answer that holds titles ends the mark that stood when it was asked
    /// for (`removal`); a removal made since keeps its own.
    static func answered(_ itemId: String, trackCount: Int, since removal: UUID?) {
        if trackCount > 0, removedHere[itemId] == removal { removedHere[itemId] = nil }
    }

    private func loadDetail() async {
        loadFailure = nil
        let stored = albumDownloads.loadCachedDetail(forItemId: item.id)
        let plan = DetailLoadPlan.decide(hasStored: stored != nil, isConnected: isOnline)
        switch plan {
        case .stored(let refresh):
            detail = stored
            let count = stored.map { Self.trackList(of: $0).chapters.count } ?? 0
            Logger.library.notice("ALBUM detail stored tracks=\(count) refresh=\(refresh) ns=\(ItemNamespace.of(item.id) ?? "-", privacy: .public)")
            guard refresh else { return }
        case .offlineMissing:
            loadFailure = .offline
            Logger.library.notice("ALBUM detail offline, not stored ns=\(ItemNamespace.of(item.id) ?? "-", privacy: .public)")
            return
        case .network:
            break
        }
        do {
            let removal = Self.removedHere[item.id]
            let accounts = DownloadManager.Accounts()
            let fetched = try await router.provider(item.id).fetchItemDetail(itemId: item.id)
            let list = Self.trackList(of: fetched)
            // A refresh takes nothing away from what is on the device, but
            // for the last title the person removed from the list here and
            // a list its server names as empty.
            let emptied = albumDownloads.deleteEmptied(fetched, askedAs: accounts)
            guard DetailLoadPlan.adopts(fetchedTrackCount: list.chapters.count,
                                        storedTrackCount: stored.map { Self.trackList(of: $0).chapters.count },
                                        emptiedHere: emptied || Self.removedHere[item.id] != nil) else {
                Logger.library.notice("ALBUM detail refresh empty, stored kept ns=\(ItemNamespace.of(item.id) ?? "-", privacy: .public)")
                return
            }
            Self.answered(item.id, trackCount: list.chapters.count, since: removal)
            detail = fetched
            // Every exit an end state: tracks, or "no tracks" said as such.
            // "Loading" never survives an answer.
            if list.chapters.isEmpty {
                loadFailure = .empty
                Logger.library.notice("ALBUM detail empty ns=\(ItemNamespace.of(item.id) ?? "-", privacy: .public)")
            } else {
                Logger.library.notice("ALBUM detail set tracks=\(list.chapters.count) source=\(list.source, privacy: .public) ns=\(ItemNamespace.of(item.id) ?? "-", privacy: .public)")
            }
        } catch {
            // Cancellation is not a failure: the page's task is bound to
            // the item, and the next appearance fetches again. It is said
            // in the log, so a page that stays on "Loading" can be read.
            guard !error.isCancellation else {
                Logger.library.notice("ALBUM detail cancelled ns=\(ItemNamespace.of(item.id) ?? "-", privacy: .public)")
                return
            }
            let reason = await CatalogPageFailure.sentence(for: error, at: "album-detail") ?? ""
            // The stored detail stays: a refresh that fails takes nothing
            // away from what is on the device.
            guard plan.failureIsThePages else {
                Logger.library.notice("ALBUM detail refresh failed, stored kept reason=\(FailureReason.of(error), privacy: .public) ns=\(ItemNamespace.of(item.id) ?? "-", privacy: .public)")
                return
            }
            if error is FreeCatalog.SourceSwitchedOff {
                loadFailure = .sourceOff
                return
            }
            // "Withdrawn" and "unreachable" are two different pages; the
            // loader tells them apart by measuring.
            loadFailure = await ArchiveMetadataLoader.isWithdrawn(itemId: item.id)
                ? .gone : .transport(reason: reason)
        }
    }

    /// The title's source is switched off. Nobody was asked, so nothing
    /// failed, and asking again cannot help: no button offers it; the page
    /// asks once the source is on again.
    static var sourceOffPage: SourceOffPage {
        SourceOffPage(title: Text("No tracks"), systemImage: "music.note")
    }

    /// Plays the album and jumps to the song at `start` (its chapter offset).
    private func play(fromTrackAt start: Double) async {
        await SharedRows.playAlbum(item, fromTrackAt: start, on: playerCoordinator)
    }

    static func duration(_ seconds: Double) -> String {
        ClockText.length(seconds)
    }
}

/// The downloader, as this page and its two download controls reach it:
/// one grip for the file instead of one per view.
@MainActor private var albumDownloads: DownloadManager { DownloadManager.shared }

/// The album's states in its head: favorite, and the download stored or
/// loading. Its own observer of the stock and of this album's phase, so a
/// progress publish re-runs these glyphs, never the track list.
private struct AlbumHeadStates: View {
    private let downloadManager = albumDownloads
    @ObservedObject private var downloadStock = DownloadManager.stock
    @ObservedObject private var downloadProgress: ItemDownloadProgress
    let itemId: String
    let favorite: Bool

    init(itemId: String, favorite: Bool) {
        self.itemId = itemId
        self.favorite = favorite
        _downloadProgress = ObservedObject(wrappedValue: DownloadManager.progress.item(itemId))
    }

    private var download: DetailDownloadState {
        if downloadManager.isDeletableDownload(itemId: itemId) { return .stored }
        if case .downloading(let fraction) = downloadProgress.phase { return .loading(fraction) }
        return .none
    }

    var body: some View {
        DetailStates(favorite: favorite, download: download)
    }
}

/// The album's download entries, in the page's menu, the cover's long press
/// and every track's context menu: delete when the album is stored, cancel
/// while it loads, otherwise the offer while online. Its own observer of the
/// stock and of this album's phase, so the entries show the current state
/// whenever they are built, and a progress publish re-runs these entries
/// instead of the whole list.
private struct AlbumDownloadMenuItems: View {
    @Environment(\.holdDownload) private var holdDownload
    private let downloadManager = albumDownloads
    @ObservedObject private var downloadStock = DownloadManager.stock
    @ObservedObject private var downloadProgress: ItemDownloadProgress
    let itemId: String
    let detail: LibraryItemDetail?
    /// The source that produced `detail`, resolved by the page.
    let provider: (any AudioProvider)?
    let isOnline: Bool

    init(itemId: String, detail: LibraryItemDetail?, provider: (any AudioProvider)?, isOnline: Bool) {
        self.itemId = itemId
        self.detail = detail
        self.provider = provider
        self.isOnline = isOnline
        _downloadProgress = ObservedObject(wrappedValue: DownloadManager.progress.item(itemId))
    }

    var body: some View {
        if downloadManager.isDeletableDownload(itemId: itemId) {
            Button(role: .destructive) {
                downloadManager.deleteDownload(itemId: itemId)
            } label: { Label("Delete Download", systemImage: "trash") }
        } else if case .downloading = downloadProgress.phase {
            Button {
                downloadManager.cancelDownload(itemId: itemId)
            } label: { Label("Cancel Download", systemImage: "xmark.circle") }
        } else if let detail, let provider, isOnline,
                  MediaDownloadOffer.isPossible(provider.capabilities, mayKeep: provider.mayKeep(itemId: detail.id)) {
            Button {
                Task {
                    await CellularDownload.start(hold: holdDownload) {
                        _ = await downloadManager.downloadByHand(item: detail, provider: provider, kind: .music)
                    }
                }
            } label: { Label("Download Album", systemImage: "arrow.down.circle") }
        }
    }
}

/// Header play control while THIS album is the active session, on a
/// server's album page and on a catalogue release. Observes the view model
/// directly so it flips Play↔Pause reactively.
struct ActiveAlbumPlayButton: View {
    @ObservedObject var viewModel: PlayerViewModel

    var body: some View {
        DetailMainButton(title: viewModel.isPlaying ? String(localized: "Pause") : String(localized: "Play"),
                         systemImage: viewModel.isPlaying ? "pause.fill" : "play.fill") {
            viewModel.togglePlayPause()
        }
    }
}
