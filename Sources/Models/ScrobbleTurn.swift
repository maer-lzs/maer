// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// When a music server counts a play: once per song of an album or a
/// playlist, as the song starts. The Subsonic and the Jellyfin provider ask
/// this one rule on every progress call.
nonisolated enum ScrobbleTurn {
    typealias Song = (id: String, start: Double)

    /// The song playing at `currentTime` within an item's songs: the last one
    /// that has started, with half a second of slack, so a position written
    /// just before the next song's start counts for that song. Nil before
    /// the first.
    static func song(at currentTime: Double, in songs: [Song]) -> Song? {
        songs.last(where: { $0.start <= currentTime + 0.5 })
    }

    /// The song whose play is counted now: the playing one, unless it is the
    /// one counted last for this item.
    static func due(_ playing: Song?, last: String?) -> String? {
        guard let playing, playing.id != last else { return nil }
        return playing.id
    }

    /// How far into a song the first call of a new run can lie: the calls
    /// come every thirty seconds.
    static let firstCallWithin: Double = 35

    /// Whether the song counted last runs once more, though no other song
    /// came between: the call lies at its beginning, and either the person
    /// started the title anew or the song was heard past its half before. A
    /// pause, a return to the app or a jump inside the song is the same run.
    static func runsAgain(offset: Double, reached: Double, length: Double, startedAnew: Bool) -> Bool {
        guard offset <= firstCallWithin else { return false }
        if startedAnew { return true }
        let half = length > 0 ? length / 2 : firstCallWithin
        return reached >= half && reached > offset + 5
    }
}

/// The song each item counted last, and the one way a music provider counts
/// a play: booked before it is sent, so a call during the send does not
/// count it twice, and taken back when the server refuses, so the next call
/// asks again. A class, because the booking stands across the send.
///
/// It also holds the songs of what plays: the provider's own list of an item
/// is the one its pages show, which a removed song, a reload of the page or
/// a switch in the settings changes, while the player goes on with the list
/// it loaded.
@MainActor
final class ScrobbleBook {
    private(set) var last: [String: String] = [:]
    /// How far the song counted last was heard in its run.
    private var reached: [String: Double] = [:]
    /// Items the person started since their last call.
    private var startedAnew: Set<String> = []
    private var playing: [String: [ScrobbleTurn.Song]] = [:]
    private(set) var account: String?
    /// The songs a title was downloaded with, in the order it plays them;
    /// nil for one that is not on this device.
    private let kept: (String) -> [ScrobbleTurn.Song]?

    init(kept: @escaping (String) -> [ScrobbleTurn.Song]? = { _ in nil }) { self.kept = kept }

    /// A song booked as counted, on its way to the server.
    struct Booking {
        let song: String
        let itemId: String
        let account: String?
    }

    /// Counts the song playing in `itemId` when it is due. `offset` is the
    /// place in the song, `length` its length, zero when unknown. A refused
    /// count comes back with its song for the provider's own line; nil
    /// otherwise.
    func count(_ playing: ScrobbleTurn.Song?, offset: Double = 0, length: Double = 0, in itemId: String,
               send: (String) async throws -> Void) async -> (song: String, error: Error)? {
        guard let booking = book(playing, offset: offset, length: length, in: itemId) else { return nil }
        return await self.send(booking, by: send)
    }

    /// The booking alone, in one step: nil when the song is not due.
    func book(_ playing: ScrobbleTurn.Song?, offset: Double = 0, length: Double = 0, in itemId: String) -> Booking? {
        let anew = startedAnew.remove(itemId) != nil
        let again = playing != nil && ScrobbleTurn.runsAgain(offset: offset, reached: reached[itemId] ?? 0, length: length,
                                                             startedAnew: anew)
        guard let due = ScrobbleTurn.due(playing, last: again ? nil : last[itemId]) else {
            reached[itemId] = max(reached[itemId] ?? 0, offset)
            return nil
        }
        last[itemId] = due
        reached[itemId] = offset
        return Booking(song: due, itemId: itemId, account: account)
    }

    /// Sends what is booked, and takes it back when the server refuses.
    func send(_ booking: Booking, by send: (String) async throws -> Void) async -> (song: String, error: Error)? {
        do {
            try await send(booking.song)
            return nil
        } catch {
            // The booking of an account that took the place meanwhile stays,
            // and the one of a song that was counted since.
            if account == booking.account, last[booking.itemId] == booking.song { last[booking.itemId] = nil }
            return (booking.song, error)
        }
    }

    /// The person started the item: it plays the songs its load learned, and
    /// a song at its beginning counts again. A run that was counted at its
    /// very beginning just now is this one.
    func starts(_ itemId: String, songs: [ScrobbleTurn.Song]?) {
        if let songs = kept(itemId) ?? songs, !songs.isEmpty { playing[itemId] = songs }
        if (reached[itemId] ?? 0) >= 5 { startedAnew.insert(itemId) }
    }

    /// The songs of what plays under this id: the ones it began with, else
    /// the ones it was downloaded with, else the ones `learned` now, which
    /// it keeps from here on.
    func songs(of itemId: String, learned: [ScrobbleTurn.Song]?) -> [ScrobbleTurn.Song]? {
        if let held = playing[itemId] { return held }
        guard let songs = kept(itemId) ?? learned, !songs.isEmpty else { return nil }
        playing[itemId] = songs
        return songs
    }

    /// The account the ids belong to: another one starts an empty book, the
    /// same one keeps it, however often the source is configured anew.
    /// `goesOn`: the same one under the address its server moved to.
    func take(account now: String, goesOn: Bool = false) {
        defer { account = now }
        guard let account, account != now, !goesOn else { return }
        last = [:]
        reached = [:]
        startedAnew = []
        playing = [:]
    }

    /// The name of an account in this book: https after http, another case
    /// or a port that says nothing leave it the same.
    static func account(server: String, user: String) -> String { ServerAddressSwitch.accountName(address: server, user: user) }
}
