// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import OSLog
import WidgetKit

/// The one writer of the rows of the large and medium "Continue"
/// (`ContinueRows`). The home page hands it what one pass knows; the rows
/// come from `ContinueBySource.rows`, the covers go to the store
/// `.continueRows`. The player never writes the rows.
enum ContinueRowsWriter {
    /// What one pass of the home page knows of a title, read where the
    /// home page reads it: the library entry of a book, the episode's or
    /// album's server progress, the station of a radio row, and this
    /// device's mark.
    static func card(for id: String, entry: LibraryEntry?, item: LibraryItem?, station: RadioStation?,
                     serverProgress: BookProgress?) -> ContinueBySource.Card? {
        let markedForm = ListeningStore.startedForm(id)
        let symbol = MediaFamily.placeholderSymbol(for: id, markedForm: markedForm)
        if let station {
            return ContinueBySource.Card(title: RadioMapping.displayName(station.name), subtitle: nil, kindSymbol: symbol,
                                         markedForm: nil, isLive: true)
        }
        guard let item = entry?.item ?? item else { return nil }
        let duration = item.media?.duration
        let local = ListeningStore.mark(id).map {
            BookProgress.fromDeviceMark(position: $0.position, updatedAtMs: $0.updatedAtMs,
                                        markedDuration: $0.duration, itemDuration: duration, tail: 0)
        }
        return ContinueBySource.Card(title: item.title, subtitle: item.author, kindSymbol: symbol,
                                     markedForm: markedForm, isLive: false,
                                     local: local, server: entry?.progress ?? serverProgress, duration: duration)
    }

    /// Writes the rows with the moment of the pass, every pass, so the
    /// widget knows which title was heard after it. The widget reloads when
    /// the rows changed, or when the new moment leaves out the title of
    /// the player's snapshot that the earlier one let in
    /// (`WidgetRows.passMovesTitle`); covers only for changed rows.
    /// `reload` asks the widget to draw anew, `load` and `save` are the rows
    /// of the app group; a witness hands in its own.
    static func write(_ rows: [WidgetSourceRow], passAtMs: Double,
                      reload: () -> Void = { ContinueRowsWriter.reload() },
                      load: () -> ContinueRows? = { ContinueRows.load() },
                      save: (ContinueRows) -> Bool = { $0.save() }) async {
        let previous = load()
        // A pass computed before the rows written does not write over them.
        guard ContinueBySource.takesPass(passAtMs: passAtMs, storedPassAtMs: previous?.passAtMs) else {
            Logger.library.notice("WIDGET rows not written: the pass is older than the rows written")
            return
        }
        let changed = previous?.rows != rows
        guard save(ContinueRows(rows: rows, passAtMs: passAtMs)) else {
            Logger.library.notice("WIDGET rows not written count=\(rows.count, privacy: .public)")
            return
        }
        guard changed else {
            if WidgetRows.passMovesTitle(oldPassAtMs: previous?.passAtMs, newPassAtMs: passAtMs,
                                         snapshot: WidgetSnapshot.load()) {
                reload()
            }
            return
        }
        reload()
        let covered = rows.compactMap { row in row.cover.map { (id: row.itemId, name: $0) } }
        let wrote = await WidgetCoverWriter.write(covered, into: .continueRows) {
            switch ContinueRows.readFile() {
            case .rows(let stored): Set(stored.rows.compactMap(\.cover))
            case .absent: []
            case .unreadable: nil
            }
        }
        if wrote { reload() }
    }

    /// A server left the device (`ServerLeaving`): its titles go from the
    /// rows (`owns`, the family's namespace), and the player's snapshot
    /// with its cover when it is one of them; a station, an RSS episode and
    /// a catalogue title stay, as on the home page. The other rows stay as
    /// the home page still shows them; `allRows` takes them too, for a sign
    /// out after which the app shows the welcome page and the home page
    /// does not compute. The moment is now, so a snapshot heard before
    /// stays out too; the next pass writes anew.
    static func forgetServer(_ owns: (String) -> Bool, allRows: Bool = false) async {
        dropSnapshot(ifOwnedBy: owns)
        guard !allRows else {
            await write([], passAtMs: Date().timeIntervalSince1970 * 1000)
            return
        }
        let read = ContinueRows.readFile()
        guard ContinueRows.mayCut(read) else {
            Logger.library.notice("WIDGET rows not cut for a server that left: the file does not read")
            return
        }
        let stored = if case .rows(let rows) = read { rows.rows } else { [WidgetSourceRow]() }
        await write(stored.filter { !owns($0.itemId) }, passAtMs: Date().timeIntervalSince1970 * 1000)
    }

    private static func dropSnapshot(ifOwnedBy owns: (String) -> Bool) {
        guard let id = WidgetSnapshot.load()?.itemId, owns(id) else { return }
        WidgetSnapshot.remove()
        reload()
    }

    /// A source switched or another device's choices adopted: a home pass
    /// follows only if the library changes, so the rows are cut here to the
    /// titles that still stand on the home page (`ContinueBySource.keepingStanding`).
    static func keepStanding(_ sourceRead: (String) -> Bool) async {
        let read = ContinueRows.readFile()
        guard ContinueRows.mayCut(read) else {
            Logger.library.notice("WIDGET rows not cut after a switch: the file does not read")
            return
        }
        let stored = if case .rows(let rows) = read { rows } else { ContinueRows?.none }
        let kept = ContinueBySource.keepingStanding(stored, snapshotItemId: WidgetSnapshot.load()?.itemId,
                                                    nowMs: Date().timeIntervalSince1970 * 1000,
                                                    sourceRead: sourceRead)
        await write(kept.rows, passAtMs: kept.passAtMs)
    }

    /// The same with the source of each title. A source whose access is not
    /// read yet is not signed out, and its titles stay.
    static func keepStanding(provider: (String) -> any AudioProvider) async {
        await keepStanding({ id in
            let source = provider(id)
            return ContinueBySource.sourceStands(available: source.isAvailable, accessUnknown: source.accessUnknown)
        })
    }

    /// Asks the Continue widget to draw anew: after its rows and after a
    /// snapshot the end of the app paused.
    static func reload() {
        WidgetCenter.shared.reloadTimelines(ofKind: "ContinueListeningWidget")
    }
}
