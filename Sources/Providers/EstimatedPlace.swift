// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import OSLog

/// The part and the place in it of a Gutenberg work whose durations are
/// estimated. A stand counted over estimated durations must not travel, but
/// the part (a file) and the time in it are no estimate: they stay on this
/// device, so a failed read behind does not lose two hours of listening.
/// One row per title in its own table of the person's database; no carrier
/// and no sync reads it. When the real durations come, the place becomes a
/// stand and goes; a real stand of the title goes first.
///
/// It belongs to its person like the stands: another account of Mär Sync
/// begins at none of these places and removes none, and at the return they
/// are there (`ShelfLogOwner`).
@MainActor
final class EstimatedPlace {
    struct Place: Equatable, Sendable {
        let track: Int
        let offset: Double
    }

    private let keeper: RowKeeper<[Double]>
    /// False keeps the places in memory only.
    private let isKept: Bool
    /// How many rows were written, for a witness.
    private(set) var writes = 0
    private var places: [String: [Double]] = [:]

    /// The account signed in now; a witness hands in its own.
    let identity: () -> String?
    /// Hands the places to the account that holds the device's stock, by the
    /// one hand-over of the logs; while it holds, no place is told and what
    /// is kept waits for its account.
    let shelfOwner: ShelfLogOwner<[Double], HeldNote>

    /// What waits for a held hand-over: a place kept, or gone.
    nonisolated enum HeldNote: Codable, Equatable, Sendable {
        case kept(id: String, track: Int, offset: Double, atMs: Double)
        case gone(id: String)
    }

    /// The app's one store of kept places, read once. Enrolled where it is
    /// built, so a change of account reaches it at its moment.
    static let shared = AccessFollowers.enrolled(EstimatedPlace(database: .shared))

    /// `database` nil keeps the places in memory only.
    init(database: MaerDatabase?, identity: @escaping () -> String? = { AccessFollowers.identity }) {
        let rows = database ?? MaerDatabase(path: ":memory:")
        self.identity = identity
        isKept = database != nil
        keeper = RowKeeper(database: rows, table: .estimatedPlace, label: "ESTIMATEDPLACE")
        shelfOwner = ShelfLogOwner(family: "estimated-place", label: "ESTIMATEDPLACE", logger: .library,
                                   one: "place", many: "places", keeper: keeper, database: rows)
        if isKept { places = keeper.startNow() ?? [:] }
        // Rows read after a failed start join, the word of this run first:
        // one place kept meanwhile took all the others away.
        keeper.adopt = { [weak self] rows in
            guard let self else { return }
            self.places = RowKeeper.union(read: rows, run: self.places)
        }
        shelfOwner.entries = { [weak self] in self?.places ?? [:] }
        shelfOwner.setEntries = { [weak self] in self?.places = $0 }
        shelfOwner.release = { [weak self] notes in notes.forEach { self?.run($0) } }
    }

    /// A held call, run now.
    private func run(_ note: HeldNote) {
        switch note {
        case let .kept(id, track, offset, atMs): self.note(id, track: track, offset: offset, atMs: atMs)
        case let .gone(id): drop(id)
        }
    }

    /// Written only when the part changed or the place moved by five
    /// seconds; the clock asks every five seconds, and a row per ask is a
    /// write per ask.
    func note(_ itemId: String, track: Int, offset: Double, atMs: Double) {
        if shelfOwner.waits(.kept(id: itemId, track: track, offset: offset, atMs: atMs)) { return }
        if let held = places[itemId], held.count >= 2, WholeNumber.of(held[0]) == track, abs(held[1] - offset) < 5 { return }
        places[itemId] = [Double(track), offset, atMs]
        save()
    }

    /// Nil too while the places are still another account's.
    func place(_ itemId: String) -> Place? {
        shelfOwner.followIfHeld()
        guard !shelfOwner.hold.isHeld, let row = places[itemId], row.count >= 2, row[0] >= 0, let track = WholeNumber.of(row[0]) else { return nil }
        return Place(track: track, offset: max(0, row[1]))
    }

    func drop(_ itemId: String) {
        if shelfOwner.waits(.gone(id: itemId)) { return }
        guard places.removeValue(forKey: itemId) != nil else { return }
        save()
    }

    private func save() {
        writes += 1
        guard isKept else { return }
        keeper.write(emptying: .allowed) { [weak self] in self?.places ?? [:] }
    }

    /// The start of the part plus the time in it, over the tracks as they
    /// are now (estimated or real: the part is the same file). A part that
    /// is not there gives the start of the book.
    static func position(of place: Place, tracks: [ABSAudioTrack]) -> Double {
        guard tracks.indices.contains(place.track) else { return 0 }
        return (tracks[place.track].startOffset ?? 0) + place.offset
    }
}

/// The account calls come from the one hand-over of the logs (`ShelfLog`).
extension EstimatedPlace: ShelfLog {
    var followerName: String { "estimated-place" }
}
