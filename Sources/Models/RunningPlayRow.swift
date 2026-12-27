// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Synchronization

/// What this device keeps of a play for the next start of the app
/// (`RunningPlay`), beside the stand of the title in the stock. It never
/// leaves the device. A play that waits for a further place of another device
/// has one, and one that holds such a place.
nonisolated struct RunningPlayRow: Equatable, Sendable {
    /// So many titles are kept, those written last.
    static let limit = RunningPlay.leftKept
    /// So many stretches heard are kept, those nearest to the place.
    static let stretchesKept = 10
    /// A row nothing was written into for so long waits no more. A device
    /// can lie in a drawer for a season and still bring a further place;
    /// after that a place of then is no surprise anybody wants.
    static let keptDays: Double = 90
    /// A stand so far behind the place of the row was chosen: a key back and
    /// the last seconds before an end of the app move it less.
    static let chosenBehind: Double = 30

    /// The moment of the stand the play began at; 0 for a title this device
    /// held no stand of.
    var beganMs: Double
    /// The seconds heard since.
    var heard: Double
    /// The place here when the row was written, and that moment.
    var place: Double
    var writtenMs: Double
    /// What sounded here, in whole seconds, and the place itself: an echo of
    /// it is no place of another device.
    var sounded: [ClosedRange<Double>] = []
    /// The further place that is held, which the stock has instead of the
    /// one here.
    var held: SyncRules.DeviceStand?

    /// The stored form: numbers under a name each, so a later version adds a
    /// name and still reads the rows of this one, and this one passes over a
    /// name it does not know.
    typealias Stored = [String: [Double]]
    private enum Name: String { case began, heard, place, written, sounded, held }

    var stored: Stored {
        var out: Stored = [Name.began.rawValue: [beganMs], Name.heard.rawValue: [heard],
                           Name.place.rawValue: [place], Name.written.rawValue: [writtenMs]]
        if !sounded.isEmpty { out[Name.sounded.rawValue] = sounded.flatMap { [$0.lowerBound, $0.upperBound] } }
        if let held { out[Name.held.rawValue] = [held.position, held.atMs] }
        return out
    }

    init(beganMs: Double, heard: Double, place: Double, writtenMs: Double,
         sounded: [ClosedRange<Double>] = [], held: SyncRules.DeviceStand? = nil) {
        self.beganMs = beganMs
        self.heard = heard
        self.place = place
        self.writtenMs = writtenMs
        self.sounded = sounded
        self.held = held
    }

    /// Nil for a value that is no such row, which then says nothing.
    init?(stored: Any) {
        guard let fields = stored as? Stored, fields.values.joined().allSatisfy(\.isFinite) else { return nil }
        func number(_ name: Name) -> Double? { fields[name.rawValue].flatMap { $0.count == 1 ? $0[0] : nil } }
        guard let began = number(.began), began >= 0, let heard = number(.heard), (0..<RunningPlay.ownPlaceAfter).contains(heard),
              let place = number(.place), let written = number(.written) else { return nil }
        self.init(beganMs: began, heard: heard, place: place, writtenMs: written)
        let ends = fields[Name.sounded.rawValue] ?? []
        guard ends.count.isMultiple(of: 2) else { return nil }
        for index in stride(from: 0, to: ends.count, by: 2) {
            guard ends[index] <= ends[index + 1] else { return nil }
            sounded.append(ends[index]...ends[index + 1])
        }
        if let numbers = fields[Name.held.rawValue] {
            guard let stand = SyncRules.DeviceStand(numbers) else { return nil }
            held = stand
        }
    }

    /// The stretches of `before` and `seconds`, joined where nothing between
    /// two of them would count as unheard, those nearest to `place`.
    static func stretches(of seconds: Set<Double>, and before: [ClosedRange<Double>], near place: Double) -> [ClosedRange<Double>] {
        var out: [ClosedRange<Double>] = []
        for next in (before + seconds.map { $0...$0 }).sorted(by: { $0.lowerBound < $1.lowerBound }) {
            if let last = out.last, next.lowerBound <= last.upperBound + 2 * RunningPlay.tolerance + 1 {
                out[out.count - 1] = last.lowerBound...max(last.upperBound, next.upperBound)
            } else {
                out.append(next)
            }
        }
        func distance(_ stretch: ClosedRange<Double>) -> Double { max(stretch.lowerBound - place, place - stretch.upperBound, 0) }
        return out.sorted { distance($0) < distance($1) }.prefix(stretchesKept).sorted { $0.lowerBound < $1.lowerBound }
    }

    /// The play as it goes on beside `stand`, the stand of the title in the
    /// stock now; nil once it waits for nothing. A version of the app that
    /// keeps no rows can have moved the stand since: what lies between
    /// counts as heard, and a place well behind as chosen.
    func goesOn(beside stand: SyncRules.DeviceStand, nowMs: Double) -> RunningPlayRow? {
        guard stand.atMs >= beganMs, abs(nowMs - writtenMs) < Self.keptDays * 86_400_000 else { return nil }
        if held == stand { return self }
        // Moved since it was held: that stand is a word of its own.
        if held != nil, stand.atMs > writtenMs { return nil }
        var row = self
        // The end of the app came before the stock had the held place.
        row.held = nil
        row.place = stand.position
        let on = stand.position - place, second = stand.position.rounded(.down)
        guard on >= -Self.chosenBehind else {
            row.beganMs = stand.atMs
            row.heard = 0
            row.sounded = [second...second]
            return row
        }
        row.heard += max(0, on)
        guard row.heard < RunningPlay.ownPlaceAfter else { return nil }
        row.sounded.append(min(place.rounded(.down), second)...second)
        return row
    }

    // MARK: The table

    /// A read and its write are one step: a play is told on the main actor
    /// and off it. Taken before the locks of the plays and of the owner,
    /// never under one of them.
    private static let step = Mutex(())

    private static func table(in defaults: UserDefaults) -> [String: Any] {
        defaults.dictionary(forKey: AppStorageKeys.runningPlays) ?? [:]
    }

    private static func write(_ table: [String: Any], in defaults: UserDefaults) {
        CorruptStore.setAsideUnlessTable(of: Any.self, defaultsKey: AppStorageKeys.runningPlays, defaults: defaults, label: "PLAYS kept")
        AppStorageKeys.set(table.isEmpty ? nil : table, for: AppStorageKeys.runningPlays, in: defaults)
    }

    /// Every row that reads, by title.
    static func all(in defaults: UserDefaults) -> [String: RunningPlayRow] {
        table(in: defaults).compactMapValues { RunningPlayRow(stored: $0) }
    }

    /// Keeps the row of a title, or none, for the account of `epoch` alone:
    /// asked in the step, so none lands among the rows of the next account.
    /// `asked` says it there too, so the later write has the later word. Past
    /// the limit those written longest ago go, never this one.
    static func keep(of itemId: String, epoch: Int, in defaults: UserDefaults = AppStorageKeys.store, _ asked: () -> RunningPlayRow?) {
        step.withLock { _ in
            guard epoch == ListeningStore.ownerEpoch(in: defaults) else { return }
            let row = asked()
            var table = Self.table(in: defaults)
            guard row != nil || table[itemId] != nil else { return }
            table[itemId] = row?.stored
            let written = table.filter { $0.key != itemId }.mapValues { RunningPlayRow(stored: $0)?.writtenMs ?? 0 }
            for (id, _) in written.sorted(by: { $0.value < $1.value }).prefix(max(0, table.count - limit)) { table[id] = nil }
            write(table, in: defaults)
        }
    }

    /// The rows `travels` names, as they rest with the stands of an account.
    static func resting(where travels: (String) -> Bool, in defaults: UserDefaults) -> [String: Stored] {
        all(in: defaults).filter { travels($0.key) }.mapValues(\.stored)
    }

    /// Another account owns the stands: its rows take the place of those
    /// `travels` names.
    static func replace(with incoming: [String: Stored], where travels: (String) -> Bool, in defaults: UserDefaults) {
        step.withLock { _ in
            let before = Self.table(in: defaults)
            let kept = before.filter { !travels($0.key) }
            guard kept.count < before.count || !incoming.isEmpty else { return }
            write(kept.merging(incoming) { $1 }, in: defaults)
        }
    }
}
