// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Combine
import Foundation

// What a surface shows for the state it is in, each asked by its one view.

/// The search's hits in two parts: the person's own sections and the card
/// of the open catalogs, which holds the kind its scope asks for. A kind
/// stands in one of the two, never in both.
enum SearchCatalogCard {
    static func kind(in scope: SearchScope) -> SearchResult.Kind {
        scope == .audiobooks ? .catalogBook : .catalogShow
    }

    static func split(_ sections: [GlobalSearchModel.Section], scope: SearchScope)
        -> (own: [GlobalSearchModel.Section], catalog: GlobalSearchModel.Section?) {
        let card = kind(in: scope)
        return (sections.filter { $0.kind != card && $0.kind != .catalogShow && scope.kinds.contains($0.kind) },
                sections.first { $0.kind == card })
    }
}

/// The question the search page asks: the text, and which catalog answers
/// it (the free books in the book scope, the podcast directory elsewhere).
/// Another question is asked anew; a change of scope with the same catalog
/// only shows the hits otherwise.
nonisolated struct SearchQuestion: Equatable, Sendable {
    let query: String
    let asksBooks: Bool

    init(query: String, scope: SearchScope) {
        self.query = query
        asksBooks = scope == .audiobooks
    }
}

/// One load behind a tile of the search's deck. A second tap on the tile
/// while it runs asks nothing, a tap on another one takes its place. Its
/// answer lands only while the page still asks the same: a changed scope or
/// text, or a closed search, drops it.
@MainActor
final class SearchDeckLoad {
    private var running: (tile: String, task: Task<Void, Never>)?
    private var turn = 0

    func start<Answer>(_ tile: String, asked: @escaping @MainActor () -> String, load: @escaping @MainActor () async -> Answer,
                       land: @escaping @MainActor (Answer) -> Void) {
        guard running?.tile != tile else { return }
        cancel()
        let own = turn, question = asked()
        running = (tile, Task {
            let answer = await load()
            guard own == turn, !Task.isCancelled else { return }
            running = nil
            guard AskedStill.current(asked: question, now: asked()) else { return }
            land(answer)
        })
    }

    func cancel() {
        turn += 1
        running?.task.cancel()
        running = nil
    }
}

/// A draw behind the symbol at a row's heading. A second tap waits for it,
/// and it ends with the page: the page's state holds this object, so a
/// heading that only scrolls out of sight ends nothing. Another tab or a
/// pushed page keeps the page below, and with it the draw.
@MainActor
final class HeadingDraw: ObservableObject {
    @Published private(set) var isRunning = false
    private var running: Task<Void, Never>?

    func start(_ draw: @escaping @MainActor () async -> Void) {
        guard !isRunning else { return }
        isRunning = true
        running = Task { [weak self] in
            await draw()
            self?.isRunning = false
        }
    }

    deinit { running?.cancel() }
}

/// Which rows of Start hold something. The page says "Nothing here yet"
/// only when none of them does.
nonisolated struct StartRows: Equatable, Sendable {
    var continued: Bool
    var upNext: Bool
    var listenAgain: Bool
    var episodes: Bool
    var added: Bool
    var rediscover: Bool
    /// The lists of the device, added by the view that observes them.
    var lists: Bool

    var holdNothing: Bool {
        !(continued || upNext || listenAgain || episodes || added || rediscover || lists)
    }
}

/// The colours of several covers before their cards are drawn, side by side
/// and at most for the budget: a server that hangs keeps no page waiting,
/// its card takes the colour when the cover comes.
enum CoverPrewarm {
    static func run(_ urls: [URL?], budget: Double = SourceBudget.seconds,
                    one: @escaping @Sendable (URL) async -> Void = { await CoverColorLoader.prewarm(url: $0) }) async {
        let covers = urls.compactMap { $0 }
        _ = await SourceBudget.value(default: false, label: "cover colours", budget: budget, onLate: nil) {
            await withTaskGroup(of: Void.self) { group in
                for cover in covers { group.addTask { await one(cover) } }
            }
            return true
        }
    }
}

/// What the library's section of the books tab says beside its grid. A
/// failed load is said also while books of another source or of this device
/// stand there: they are not the server's. A source the person switched off
/// is not asked, so nothing is known of its library, least of all that it
/// is empty.
nonisolated enum BookshelfState: Equatable, Sendable {
    case loading, failed(String), empty, off, shelf

    static func of(isLoading: Bool, error: String?, holdsBooks: Bool, sourceOn: Bool) -> BookshelfState {
        if !sourceOn { return holdsBooks ? .shelf : .off }
        if isLoading, !holdsBooks { return .loading }
        if let error { return .failed(error) }
        return holdsBooks ? .shelf : .empty
    }
}

/// What the library and Start say when the books came and their progress did
/// not: old marks would pass for new ones, and none at all for unheard books.
nonisolated enum ProgressNotice: Equatable, Sendable {
    case lastKnown, nothingKnown

    static func of(known: [String: BookProgress]) -> ProgressNotice { known.isEmpty ? .nothingKnown : .lastKnown }

    var sentence: LocalizedStringResource {
        switch self {
        case .lastKnown: "Your progress could not be loaded. You see the last known one."
        case .nothingKnown: "Your progress could not be loaded."
        }
    }
}

/// The detail a book's page shows: the server's, or the one kept with the
/// download while the server does not answer. Failed only without either.
nonisolated struct BookPageDetail: Equatable, Sendable {
    let detail: LibraryItemDetail?
    let failed: Bool

    static func of(fetched: LibraryItemDetail?, kept: LibraryItemDetail?, wasCancelled: Bool) -> BookPageDetail {
        let detail = fetched ?? kept
        return BookPageDetail(detail: detail, failed: detail == nil && !wasCancelled)
    }
}

/// The download capsule of a book's page.
nonisolated enum BookDownloadShown {
    /// The stored form, unless a check of the download runs, waits or
    /// failed: that is shown with its progress and its reason.
    static func stored(deletable: Bool, hasPhase: Bool) -> Bool {
        deletable && !hasPhase
    }

    /// Whether a check by hand found every file: it then began nothing and
    /// shows nothing else, so the page answers with a line.
    static func isWhole(began: Bool, trackCount: Int, present: Set<Int>) -> Bool {
        !began && DownloadManager.isComplete(trackCount: trackCount, present: present)
    }
}

/// What the page of the groups is made of: a book that comes or goes, and
/// a new name of an author, a series or a genre.
nonisolated enum BookGroupsToken {
    static func of(_ entries: [LibraryEntry]) -> UInt64 {
        ContentToken.of(entries.map { entry in
            let facts = entry.item.media?.metadata
            return ([entry.id, entry.item.author ?? "", facts?.seriesName ?? ""] + (facts?.genres ?? []))
                .joined(separator: "\n")
        })
    }
}

/// A finger on the scrubber. It is let go once, whether the drag ended or
/// the system took it away (a system gesture, a call).
nonisolated struct ScrubHold: Equatable, Sendable {
    private(set) var held = false

    /// True for the first move of a drag.
    mutating func moved() -> Bool {
        defer { held = true }
        return !held
    }

    /// True for the first of the two ends a drag may report.
    mutating func released() -> Bool {
        defer { held = false }
        return held
    }
}

/// A step on the scrubber without a finger, by VoiceOver or a keyboard.
nonisolated enum ScrubStep {
    /// Begin, set, let go, like a drag: a caller that hears the beginning
    /// puts the bar where the player is, so a place set before is lost.
    static func choose(_ next: Double, set: (Double) -> Void, onEditingChanged: (Bool) -> Void) {
        onEditingChanged(true)
        set(next)
        onEditingChanged(false)
    }
}

/// The page behind a row of `MediaTypeSources`, each named. An id without
/// one is no link.
nonisolated enum SourcePage: Equatable, Sendable {
    case audiobookshelf, subsonic, jellyfin, podcasts, localFiles, radio, openCatalogs

    static func of(_ sourceId: String) -> SourcePage? {
        switch sourceId {
        case "abs": .audiobookshelf
        case "subsonic": .subsonic
        case "jellyfin": .jellyfin
        case "gpodder", "pinchflat", "rss": .podcasts
        case "local-files": .localFiles
        case "radio-browser": .radio
        case "free-catalogs": .openCatalogs
        default: nil
        }
    }
}

/// The session the Audiobookshelf page read its libraries for. Another one
/// (a sign-in, a sign-out, another server) is asked anew.
nonisolated enum ABSPageSession {
    static func key(isLoggedIn: Bool, address: String) -> String? {
        isLoggedIn ? address : nil
    }
}
