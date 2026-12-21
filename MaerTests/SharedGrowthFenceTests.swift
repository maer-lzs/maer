// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// Views reach singletons (`Something.shared`) in hundreds of places. That is
/// the stock, not the aim: a view that asks a singleton cannot be previewed or
/// tested with anything else in that seat.
///
/// **Counted** are non-comment lines under `Sources/Views` that name `.shared`,
/// and the same count over all of `Sources`. A file that merely LIVES under
/// `Sources/Views` while being a store or a rule counts too, which matters
/// whenever the number is quoted.
///
/// **The rule:** the numbers may only fall, and every slice writes back the
/// MEASURED value. A cap that is not written back stops being one; this fence
/// once sat at 630 while the count was 599, and would have let thirty one new
/// grips through without turning red.
///
/// **The one thing worth remembering**, and it is what the second number is
/// for: a grip that moves behind a door LEAVES the views count and reappears
/// in the door's file, so the views number falls for a move exactly as it
/// falls for a real cut. **If the views count fell and the total did not, it
/// was a move.**
///
/// **What no counter says is the GAIN**, because after a collapse somebody
/// still knows the singleton, so "decoupled" is never the honest word. Four
/// kinds, and every slice names its own: fewer OBSERVERS, which is render
/// time · a REPLACEABLE seat, which is testability · LAYERING, where a caller
/// stops knowing what it had no business knowing · FREEDOM FROM
/// CONTRADICTION, where nothing falls at all and the gain is that two
/// statements about one fact can no longer drift apart.
///
/// **The history of these numbers lives in git and in the reports.** It used
/// to live here, twelve table rows and two paragraphs of it, and that was the
/// only part of this file nobody checked: every line a claim about a count,
/// with no witness. One of them stood wrong for three slices, and one German
/// paragraph had lost its own sentence halfway through. A fence against stale
/// numbers whose head goes stale is the proof of its own rule.
struct SharedGrowthFenceTests {
    /// Grips on singletons in `Sources/Views`, measured 371 (the lock on
    /// every feed surface: Rediscover show and episode, recommendation tile,
    /// an episode on the mixed page, the Continue page ask the one question;
    /// the book page stopped asking the application for its screen; the
    /// episode row and page read the subscriptions through one property, and
    /// the catalogue page asks the stock service it observes, which pays for
    /// the explicit mark, the album's songs, the tap that expands the bar and
    /// the progress report beside the diagnostics; the album's songs moved
    /// on into the music loader, a move, so the total stays; the album and
    /// playlist menu and the Browse page's lanes brought five and paid them:
    /// the songs an album shuffles moved into `CollectionSongs`, a move, the
    /// two queue entries of the collection menu and of the song menu read
    /// the queue through one property each, and the music deck counts the
    /// download stock it already observes; the root's request for a
    /// routine reads the lists through one property and paid with the two
    /// subscription reads the root already observes, so it fell to 371; the
    /// routines row on Start observes the lists in its own sheet instead of
    /// the root, a move, so the total stays; the automatic download asks
    /// the shared judgement and holds no grip on the progress store of its
    /// own, so it falls to 370; the episode row takes its facts from the
    /// list that observes the subscriptions and the episode page asks the
    /// show sources it already reads, so it falls to 368; the music
    /// catalogue area page nobody opened is removed with its grip, so it
    /// falls to 367; the map of sources observes the session so a sign-in
    /// on the page it led to shows at once, one grip, written back as
    /// measured: 368).
    /// It has fallen
    /// from 630 over the view cut; four times it was PAID rather than
    /// lowered, by folding or removing a grip in the same neighbourhood (the
    /// page of the listening history paid with a grip nobody read), and it
    /// rose and was written back as measured instead of hidden behind a default.
    /// 372, measured: "Add Chapter" observes Up Next and reads the chapters
    /// a book's entries read (two, `ChapterChainButton`), the mini player
    /// without a title names the first waiting order (one, `LibraryView`),
    /// and the hint asks the claim this device wrote last (one, `PlayingNow`).
    /// 371: the radio page carries no switch, so it no longer tells the
    /// session of a change (one fewer, `RadioSourceView`). 378: podcast
    /// folders, seven more: the tab and the subscriptions page observe the
    /// lists to keep a show of a folder out of the loose grid (two,
    /// `PodcastsView`), the row and the folder page observe the lists and
    /// the page the subscriptions for the tiles' locks (three,
    /// `PodcastFolderViews`), the sheet observes the lists and reads the
    /// subscriptions once (two, `AddShowToFolderSheet`). 379: the Musopen
    /// row observes the catalog rows, on the Music tab and on the Classical
    /// page that does not observe them itself (one, `MusopenRow`). 380:
    /// the page of all folders observes the lists, as the row does (one,
    /// `PodcastFoldersPage`). 382: the book page and the history page
    /// follow the listening revision (two, `BookDetailScreen`,
    /// `ListenHistoryScreen`). 384: a folder's settings saved in the edit
    /// sheet and the sort of the folders chosen on their page travel as
    /// choices (two, `AddShowToFolderSheet`, `PodcastFoldersPage`).
    /// 386: the place of the suggested folders in the settings observes the
    /// subscriptions and the lists, as the folders row does (two,
    /// `SmartFolderSettingsSection`).
    /// 387: the page of all Gutenberg music works is opened by the music
    /// tab's routes with the service of the kept stocks, as the Musopen page.
    /// 388: the music page holds the service of the kept stocks for its
    /// Gutenberg row, like the classical page.
    /// 387: Start and the page behind "Listen Again" no longer build the
    /// row; they read the one row of `SharedRows`, which the car reads too.
    /// 387: the music tab observes the late music values as Start does, so
    /// its Recently Played draws again when Start resolves a heard playlist
    /// (one, `MusicView.lateMusic`).
    /// 388: the snapshot of the podcast sections asks the store's index of
    /// the locks for the paid feeds, where it read the keychain once per
    /// show (one, `PodcastSections.snapshot`).
    /// 389: the Browse page observes the service of the kept stocks, so its
    /// Gutenberg tile fills once the stock is held; its two hosts hold no
    /// service to hand in (one, `BrowsePage.stockService`).
    nonisolated static let stock = 389

    /// The same count over all of `Sources`, measured 747 (the car's Up Next
    /// lists the rest of what was started behind the orders, one grip on the
    /// playback context, nothing in the car held one to fold; before that
    /// 746: the car holds the
    /// stores it reads once, where it reached them line by line; the rows
    /// the car and the tabs share reach three stores in one place; before
    /// that 747: a played mark
    /// taken from elsewhere takes its title out of Up Next: the listen log,
    /// the book library and the Audiobookshelf podcasts are each handed the
    /// one queue where they are built, three grips, nothing in their
    /// neighbourhood held one to fold; before that 744: the one place
    /// that forgets a former server ends the session's player on one of its
    /// titles, through one grip on the session; before that 743: the music
    /// catalogue area page nobody opened is removed with its grip; before
    /// that 744: Siri's start of
    /// a list reaches the player through the session, and the lists of the
    /// device have one grip for Siri and Shortcuts together; before that
    /// 743: the books of the device's search ask the session whether anyone is signed in, at the
    /// moment a pass runs, so a load still under way at the sign out adds
    /// nothing; before that 742: the one writer
    /// of the Continue widget's rows reloads that widget, as the queue
    /// reloads its own; before that 741: the app hands
    /// the widget's command its sentence for nothing found, through the
    /// session at the moment it is said, as it hands the work; before
    /// that 740: the door that
    /// continues listening leaves the podcast index to the restore's chain,
    /// which waits for it already; before that 741: the episode row
    /// and the episode page reach the subscriptions through no grip of their
    /// own; before that 743: the automatic
    /// download asks the shared judgement and holds no grip on the progress
    /// store of its own; before that 744, and 734 when the door that
    /// continues listening reaches the session and the podcast index, and
    /// the app hands the widget's command its work: three, paid by the
    /// player's open asking the downloads through one grip instead of six;
    /// before that 736: the music
    /// server asks the downloads which song keeps its cover, and the music
    /// shuffle's songs expand in the one context; before that 735: a catalogue
    /// album's songs for the tile menu take the music loader's one way, so
    /// the second grip on the catalogue in `CollectionSongs` fell; before
    /// that 736: the recommendations the Browse page's lane observes and the
    /// two moved songs questions of `CollectionSongs` stayed, three folds
    /// fell; before that 734: the listening
    /// history, the refusal on the Continue card, then the lock on every
    /// feed surface, the search door asking it for the deck, then the player
    /// asking the books shelf whether a title is a book, then the stores of
    /// the carriers' rows naming the one database once for all six, then the
    /// book page leaving the application's scenes alone). This is the
    /// number that tells a move from a collapse, and it is allowed to RISE:
    /// a store that moves into the database gains one grip on the one
    /// database, and if nothing in its neighbourhood was written twice there
    /// is nothing to fold in payment. Written back as measured when it rises
    /// and when it falls, with the reason in the report: a stock above the
    /// count lets that many new grips in unseen.
    /// 751: the map of sources observes the session (one), and a change
    /// of user at one address removes the stands queued there through the
    /// one queue, from the Jellyfin, Subsonic and Audiobookshelf ways (three).
    /// 752: Siri's continue asks the door whether anything can continue
    /// before the app opens (one, the session's door).
    /// 755: a link on maer.fm opens through the one navigation point, reads
    /// a feed nobody follows into the browsed episodes and resolves a
    /// catalog book through the session (three, in `SharedLinkOpener`, none
    /// in a view).
    /// 757: the one place a server leaves the device forgets the sets the
    /// next first answer compares with, at the episode provider and the
    /// library (two, in `AuthViewModel.forgetFormerServer`, none in a view).
    /// 759: the music tab's and the car's Listen Again date albums by the
    /// one rule, with the server's music progress the app holds
    /// (`LateMusicValues`), as Start and the mixed page do (two, in
    /// `SharedRows`, none in a view).
    /// 758: the car holds the podcast subscriptions once for its first
    /// build, its tabs and its signals (three grips are one).
    /// 757: the coordinator reaches the context through one property, as it
    /// reaches the orders.
    /// 759: the chapters of a book learned from its detail reach every
    /// surface of its chapter entries, Up Next and the rows that follow the
    /// listening revision (two, in `AppSession.bookChapters`, none in a view).
    /// 760: a book's chapters are read from its download first
    /// (`AppSession.chapterDetail`).
    /// 756: the coordinator reaches the session through its one property
    /// (four grips fewer).
    /// 757: a shared link's read asks whether this device follows the feed
    /// (one, in `SharedLinkOpener.live`, none in a view).
    /// 764, measured: the four of the views above; the claim this device
    /// saw and stamped, asked by the player's own stand (two,
    /// `PlayerViewModel`); the progress of a show's episodes for Siri (one,
    /// `AppShortcuts`); a server that is left ends its held downloads (one,
    /// `ServerLeaving`); the car reads the context through the coordinator
    /// (one fewer). 765: the coordinator's open and advance ask the session
    /// through two seams a witness replaces (`route`, `known`), one more line.
    /// 763: the radio page above, and the search bar asks the rule of radio
    /// search instead of the provider (one fewer, `SearchDoor`). 764: repeat
    /// shows its state to the system's command in one place
    /// (`PlayerViewModel.setRepeat`, one more). 772: the seven of podcast
    /// folders in the views above, and the move of the lists, which reads
    /// the store and the queue of the device (one, `PodcastFolderMigration`).
    /// 774: the download while listening reads the downloader and the
    /// session's library for Continue Listening and the series (two,
    /// `AudiobookPreloader`). 776: the Musopen row above, and the pages of
    /// the catalog remember their recordings for playback as the Jamendo
    /// pages do (one, `MusopenLoader`). 777: the advance asks the catalog
    /// for the next movement of a Musopen work (one, `PlayerCoordinator`).
    /// 778: the page of all folders observes the lists (one,
    /// `PodcastFoldersPage`). 779: the search asks the lock of its show
    /// hits once per search (one, `RSSProvider.search`). 781: the book page
    /// and the history page follow the listening revision (two). 785: the
    /// two choices of the folders above (two), a folder that goes clears
    /// its settings on the other devices (one, `MaerPlaylists`),
    /// and a folder's start of all unheard asks which episodes are
    /// downloaded (one, `RoutinePlayback`).
    /// 786: the way to Gutenberg's mirror reads the gate's rest of www
    /// (one, `GutenbergMirror.wwwRests`).
    /// 788: the two of the settings place above.
    /// 789: the catalogue rows open their own file once (`CatalogRowStore`,
    /// the one open store of the app).
    /// 790: the player keeps the place in a part of a work with estimated
    /// durations in the person's database (`EstimatedPlace`), handed in
    /// like the held unfinished titles.
    /// 791: the music works of Gutenberg become tiles in the shelf entries,
    /// beside the books (`CatalogShelfEntries.gutenbergMusic`).
    /// 792: the same grip, counted over the sources.
    /// 793: the app holds one store of the kept places of estimated works
    /// (`EstimatedPlace.shared`), where each player opened its own.
    /// 794: the rows of Gutenberg music read the kept stock through the
    /// service of the stocks (`CatalogShelfEntries.gutenbergMusicFill`).
    /// 795: the question of a row to archive.org reaches the one reader of
    /// the service's index (`CatalogIndexShelfReader.shared`), which keeps
    /// each source parsed once per version for every surface.
    /// 796: the same grip of the music page, counted over the sources.
    /// 800: "Listen Again" is one row for Start, its page and the car: it
    /// reads the device's own lists for their tiles and moments, and the
    /// car reads the albums and playlists Start resolved; the views fell by
    /// one.
    /// 801: the moment a list was heard travels; only the app's sync takes
    /// the store's hook where it starts, a witness's own sync never.
    /// 802: the app's catalog provider is handed the app's reader of the
    /// index, which tells it per source that the index answered.
    /// 803: the run of the index names the app's reader of the index, so
    /// that without Mär Sync, or with a service without a catalogue, every
    /// source has answered at the start; the inner run takes it as a seam
    /// without a default.
    /// 801: the download loop hands its reports and its task to the
    /// manager running it, not to the app's one; in the app they are the
    /// same, a witness's own manager now sees them.
    /// 802: the return to the app runs the app's catalogue index once the
    /// sync access reads, so an unknown access at start decides later.
    /// 801: the Jellyfin provider tells the session of a changed source
    /// through its one helper also after reading its libraries.
    /// 803: Continue takes the episodes begun of shows nobody follows, which
    /// the shared rows resolve through the session and place by their feed
    /// in the subscriptions (two, `SharedRows.browsedEpisodes`,
    /// `SharedRows.episodeIsFollowed`).
    /// 801: the pass that mirrored local subscriptions onto Audiobookshelf
    /// at every session start is gone, and with it two reaches.
    /// 802: the rating prompt reads the days in use from the listening
    /// stock once, when it is due and asked (`ReviewPromptBook.asksNow`).
    /// 802: the music tab observes the late music values as Start does
    /// (one, `MusicView.lateMusic`).
    /// 803: the snapshot of the podcast sections asks the store's index of
    /// the locks (one, `PodcastSections.snapshot`).
    /// 801: the player reaches the statistics store once, when it is built
    /// (`statsStore`), instead of at its three writes (two fewer).
    /// 800: the feed of an episode comes from the run's table, which holds
    /// the browsed half once (`PodcastSubscriptions.feedLookup`), and the
    /// browsed episodes of Start ask the store once per run (one fewer).
    nonisolated static let sourcesStock = 800

    /// A line that names `.shared` as the browser session of the system's
    /// sign-in window (`preferredBrowserSession: .shared`) chooses a policy,
    /// the session shared with Safari; it reaches no singleton.
    nonisolated static func sharedLines(in text: String) -> Int {
        text.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { line in
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                return !trimmed.hasPrefix("//")
                    && trimmed.replacingOccurrences(of: "preferredBrowserSession: .shared", with: "")
                        .range(of: "\\.shared\\b", options: .regularExpression) != nil
            }.count
    }

    @Test("Singleton accesses in views do not grow", .needsTheSources)
    func viewsDoNotGrowSharedAccess() throws {
        var total = 0
        var perFile: [String: Int] = [:]
        for file in ProjectFileIntegrityTests.sourceFiles() where file.path.contains("/Sources/Views/") {
            let count = Self.sharedLines(in: try SourceTree.text(file))
            total += count
            if count > 0 { perFile[file.lastPathComponent] = count }
        }
        let heaviest = perFile.sorted { $0.value > $1.value }.prefix(5).map { "\($0.key): \($0.value)" }
        let drift = StockDrift.total(total, stock: Self.stock)
        #expect(drift == nil, "views reach singletons on \(total) lines, stock is \(Self.stock) (\(drift ?? "")); heaviest: \(heaviest)")
        #expect(Self.sharedLines(in: "let vm = PlayerViewModel.shared\n// PlayerViewModel.shared in a comment\nlet x = sharedCount") == 1)
        // The policy of the sign-in window is no grip; a singleton on the same line still is.
        #expect(Self.sharedLines(in: "try await s.authenticate(using: u, preferredBrowserSession: .shared)") == 0)
        #expect(Self.sharedLines(in: "try await s.authenticate(using: u, preferredBrowserSession: .shared, x: Store.shared)") == 1)
    }

    @Test("The total stock falls too, otherwise it was only a move", .needsTheSources)
    func theWholeSourceTreeFallsToo() throws {
        var total = 0
        var perFile: [String: Int] = [:]
        for file in ProjectFileIntegrityTests.sourceFiles() {
            let count = Self.sharedLines(in: try SourceTree.text(file))
            total += count
            if count > 0 { perFile[file.lastPathComponent] = count }
        }
        let heaviest = perFile.sorted { $0.value > $1.value }.prefix(5).map { "\($0.key): \($0.value)" }
        let drift = StockDrift.total(total, stock: Self.sourcesStock)
        #expect(drift == nil,
                """
                singletons are reached on \(total) lines across Sources, stock is \
                \(Self.sourcesStock) (\(drift ?? "")); heaviest: \(heaviest). If the views count fell \
                while this one did not, the grips only moved behind a door and no \
                coupling was solved
                """)
    }
}
#endif
