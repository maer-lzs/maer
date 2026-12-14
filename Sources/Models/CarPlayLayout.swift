// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// What the car shows, pure: the tabs for the sources that are set up, the
/// length of a section, the levels a tap passes through and the player's
/// extras. The car is the app's small sibling: few taps, Continue first.
nonisolated enum CarPlayLayout {
    enum Tab: String, Equatable, CaseIterable {
        case start, audiobooks, podcasts, music, radio
    }

    /// The tabs in their order, Start always first and each other tab only
    /// with its source set up. Radio is a tab of its own only while the
    /// system allows one more; otherwise its favourites stand on Start.
    /// Never more tabs than `maximumTabCount`: the tab bar refuses more, and
    /// the last sources go; `cut` names them, so the log says which.
    static func tabs(audiobooks: Bool, podcasts: Bool, music: Bool, radio: Bool,
                     maximumTabCount: Int) -> (tabs: [Tab], radioOnStart: Bool, cut: [Tab]) {
        var tabs: [Tab] = [.start]
        if audiobooks { tabs.append(.audiobooks) }
        if podcasts { tabs.append(.podcasts) }
        if music { tabs.append(.music) }
        let radioTab = radio && tabs.count < maximumTabCount
        if radioTab { tabs.append(.radio) }
        let room = max(1, maximumTabCount)
        return (Array(tabs.prefix(room)), radio && !radioTab, Array(tabs.dropFirst(room)))
    }

    /// Whether an area carries a tab: it is on, and it holds something; or,
    /// at connect before its store is read, a source for it is set up. The
    /// build after the stores are read asks again and drops a tab whose
    /// area holds nothing.
    static func showsTab(enabled: Bool, holds: Bool, read: Bool, setUp: Bool) -> Bool {
        enabled && (holds || (!read && setUp))
    }

    /// Whether the stores count as read for the tabs: a store read while
    /// the device's access is not read yet (before the first unlock) holds
    /// nothing because it could not, not because the area is empty.
    static func storesRead(read: Bool, accessUnknown: Bool) -> Bool {
        read && !accessUnknown
    }

    /// Whether the server's audiobooks count as set up: signed in, or a
    /// sign-in that could not be read yet, which is not a sign-out.
    static func audiobooksSetUp(signedIn: Bool, accessUnknown: Bool) -> Bool {
        signedIn || accessUnknown
    }

    /// How many rows each section of one list keeps: the sections share
    /// the list's `maxItems` in their order, and at most `maxSections`
    /// sections stand. A section left without rows is dropped by its caller.
    static func fit(counts: [Int], maxItems: Int, maxSections: Int) -> [Int] {
        var left = max(0, maxItems)
        return counts.enumerated().map { index, count in
            guard index < maxSections else { return 0 }
            let kept = min(max(0, count), left)
            left -= kept
            return kept
        }
    }

    /// The rows of the two sections of up next under the one limit of the
    /// list (`fit`): what the person queued first, then the rest of what
    /// was started. Each section used to take the whole limit.
    static func upNext(orders: Int, rest: Int, maxItems: Int, maxSections: Int) -> (orders: Int, rest: Int) {
        let kept = fit(counts: [orders, rest], maxItems: maxItems, maxSections: maxSections)
        return (kept[0], kept[1])
    }

    /// One album on the page of an artist in the car: its name as the head
    /// of a section, its titles below.
    struct AlbumSection<Title> {
        let name: String
        let titles: [Title]
    }

    /// The page of an artist in the car: a section per album in the order
    /// of the artist's page in the app, its titles below, under the list's
    /// limits. `titles` nil is an album whose fetch failed; `missing`
    /// counts them, for the one line at the end of the page.
    static func artistPage<Title>(_ albums: [(name: String, titles: [Title]?)],
                                  maxItems: Int, maxSections: Int) -> (sections: [AlbumSection<Title>], missing: Int) {
        let missing = albums.filter { $0.titles == nil }.count
        let loaded = albums.compactMap { album in album.titles.map { (name: album.name, titles: $0) } }
            .filter { !$0.titles.isEmpty }
        // The line of the missing albums is a section of one row of the list.
        let line = missing > 0 ? 1 : 0
        let kept = fit(counts: loaded.map(\.titles.count), maxItems: maxItems - line, maxSections: maxSections - line)
        let sections = zip(loaded, kept).filter { $0.1 > 0 }
            .map { AlbumSection(name: $0.0.name, titles: Array($0.0.titles.prefix($0.1))) }
        return (sections, missing)
    }

    /// The last line of an artist's page while albums did not load; nil
    /// while every album loaded.
    static func missingAlbums(_ count: Int) -> String? {
        count > 0 ? String(localized: "\(count) albums did not load.") : nil
    }

    /// The pages and tabs of the car that can hold nothing.
    enum Page: Equatable, CaseIterable {
        case continueListening, latestEpisodes, listEntries, downloadedEpisodes, downloadedMusic,
             showEpisodes, shows, playlists, albums, albumTracks, artists, artistAlbums
        case tab(Tab)

        static var allCases: [Page] {
            [.continueListening, .latestEpisodes, .listEntries, .downloadedEpisodes, .downloadedMusic,
             .showEpisodes, .shows, .playlists, .albums, .albumTracks, .artists, .artistAlbums]
                + Tab.allCases.map(Page.tab)
        }
    }

    /// What an empty page or tab says, so an empty one is not blank.
    static func emptyTitle(_ page: Page) -> String? {
        switch page {
        case .continueListening: String(localized: "Nothing to continue yet.")
        case .latestEpisodes: String(localized: "Nothing new here right now.")
        case .listEntries, .showEpisodes, .downloadedEpisodes, .artists, .artistAlbums, .tab(.start):
            String(localized: "Nothing here yet")
        case .downloadedMusic: String(localized: "No downloaded music")
        case .shows, .tab(.podcasts): String(localized: "No podcasts yet")
        case .playlists: String(localized: "No playlists yet.")
        case .albums, .tab(.music): String(localized: "No music")
        case .albumTracks: String(localized: "No tracks")
        case .tab(.audiobooks): String(localized: "No books here yet.")
        case .tab(.radio): String(localized: "No stations yet")
        }
    }

    /// How many entries a section shows on a tab before its page.
    static let sectionLimit = 6

    /// The levels below the tab bar before the player: a list, then its
    /// content. A tap on the content plays.
    static let levels = 2

    /// How many templates stand on each other at most, the tab bar
    /// included: the tab bar, the `levels`, the player and the list the
    /// player opens. The system refuses a template beyond its own limit.
    static let stackLimit = 1 + levels + 2

    /// Whether one more template may be laid on a stack of `depth`.
    static func mayPush(depth: Int) -> Bool { depth < stackLimit }

    /// What showing the player does to the stack.
    enum PlayerMove: Equatable {
        /// The player is on top: nothing moves.
        case stay
        /// The player lies under something: the car goes back to it.
        case back
        /// The player is not in the stack and there is room: it is laid on.
        case push
        /// The player is not in the stack and the stack is full.
        case full
    }

    /// The player lies in the stack at most once: on top it stays, under
    /// another template the car goes back to it, and it is laid on only
    /// when it is not there and the stack has room. `playerIndex` is its
    /// place in the stack from the bottom, nil when it is not in it.
    static func playerMove(playerOnTop: Bool, playerIndex: Int?, depth: Int) -> PlayerMove {
        if playerOnTop { return .stay }
        if let playerIndex { return playerIndex == depth - 1 ? .stay : .back }
        return mayPush(depth: depth) ? .push : .full
    }

    /// What follows a tap on a title in the car.
    enum AfterOpen: Equatable {
        /// The player, as the title plays or is on its way.
        case player
        /// A hint with the sentence the app shows for the failed open.
        case hint(String)
    }

    /// The player when the title or album asked for is the one now
    /// active; for a list (`requested` nil) when the open made another
    /// title active than before it. Otherwise, when the open said why, a
    /// hint with that sentence instead of a player that would show another
    /// title or none. An open that went on without a sentence (the same
    /// title already on its way) keeps the player.
    static func afterOpen(requested: String?, activeBefore: String?, active: String?, failure: String?) -> AfterOpen {
        if let requested {
            if active == requested { return .player }
        } else if let active, active != activeBefore {
            return .player
        }
        if let failure, !failure.isEmpty { return .hint(failure) }
        return .player
    }

    /// Whether a cover in a row of covers carries its name: the system
    /// draws one from iOS 26 on. A list is known by its name alone, so
    /// without it lists stay rows of text.
    static var coversCarryNames: Bool {
        if #available(iOS 26.0, *) { return true }
        return false
    }

    /// What a page says about rows it does not show: a fetch that failed is
    /// no empty library, so it gets a line of its own.
    enum EmptyNote: Equatable {
        case nothing
        case noAnswer
    }

    static func emptyNote(failed: Bool) -> EmptyNote {
        failed ? .noAnswer : .nothing
    }

    /// The speed in the car's player: spoken titles only, books and
    /// episodes, by the same kind the remote commands follow.
    static func playerExtras(for itemId: String?, markedForm: ProgressMark.StartedForm? = nil) -> Bool {
        guard let itemId else { return false }
        return RemoteCommandRule.kind(forItem: itemId, markedForm: markedForm) == .spoken
    }

    /// Up Next in the car's player: whenever something waits behind the
    /// title, the orders or the rest of what was started, for books,
    /// episodes and songs alike. A live stream has nothing behind it.
    static func offersUpNext(for itemId: String?, markedForm: ProgressMark.StartedForm? = nil,
                             waiting: Int) -> Bool {
        guard itemId != nil, waiting > 0 else { return false }
        return RemoteCommandRule.kind(forItem: itemId, markedForm: markedForm) != .live
    }

    /// Shuffle in the car's player: songs only, and only while at least
    /// two titles of what was started wait behind the title, so a mix
    /// changes something. The orders are never mixed.
    static func offersShuffle(for itemId: String?, markedForm: ProgressMark.StartedForm? = nil,
                              waitingInContext: Int) -> Bool {
        guard itemId != nil, waitingInContext > 1 else { return false }
        return RemoteCommandRule.kind(forItem: itemId, markedForm: markedForm) == .songs
    }

    /// The next speed after `rate` among `rates`, back to the first after
    /// the last; a speed between two steps goes to the next higher one.
    static func nextRate(after rate: Double, rates: [Double]) -> Double {
        guard let first = rates.first else { return rate }
        return rates.first { $0 > rate + 0.001 } ?? first
    }
}

/// What a rebuild of the car keeps, pure.
nonisolated enum CarPlayRebuild {
    /// Whether a fetch keeps its answer for the rebuild: a rebuild that was
    /// cancelled may finish its fetch after a newer one cleared the answer,
    /// and its cancelled answer must not stand for the newer one.
    static func keepsAnswer(cancelled: Bool) -> Bool {
        !cancelled
    }

    /// What a list that waits for its answer was asked under: the template
    /// on top of the stack, and for a sorted list its sort and direction.
    struct LateAsk: Equatable, Sendable {
        var top: ObjectIdentifier?
        var sort: String = ""
        var ascending: Bool = true
    }

    /// Whether an answer that arrives after a wait still shows: only while
    /// what it was asked under still stands. The person may have opened
    /// another screen or changed the sort meanwhile, and a late list must
    /// not cover the newer view.
    static func lateAnswerShows(asked: LateAsk, now: LateAsk) -> Bool {
        asked == now
    }

    /// What the server's answers in the car were asked under: the sources
    /// set up and the title that plays.
    struct FetchKey: Equatable, Sendable {
        let sources: Int
        let playing: String?
    }

    /// Whether a rebuild asks the server again: only when the sources or
    /// the playing title changed, or the last answer failed. Play and pause
    /// rebuild from what the device holds.
    static func refetches(last: FetchKey?, now: FetchKey, lastFailed: Bool) -> Bool {
        last != now || lastFailed
    }

    /// Whether the player's speed needs a new subscription: only for
    /// another player, not for every change of the title or the orders.
    static func resubscribes(current: ObjectIdentifier?, new: ObjectIdentifier?) -> Bool {
        current != new
    }

    /// The size a picture goes to a row in: within `maximum`, its sides in
    /// proportion, never larger than it is.
    static func fitted(_ size: CGSize, within maximum: CGSize) -> CGSize {
        guard size.width > 0, size.height > 0, size.width > maximum.width || size.height > maximum.height else {
            return size
        }
        // The side that hits the limit takes it exactly; the other follows
        // in proportion, multiplied before divided.
        if maximum.width / size.width <= maximum.height / size.height {
            return CGSize(width: maximum.width, height: size.height * maximum.width / size.width)
        }
        return CGSize(width: size.width * maximum.height / size.height, height: maximum.height)
    }
}
