// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Synchronization

/// What this device keeps of a play for the next start of the app
/// (`RunningPlay`), beside the stand of the title, which names the place. It
/// never leaves the device. Only a play that still waits for a further
/// place of another device has one.
nonisolated struct RunningPlayRow: Equatable, Sendable {
    /// So many titles are kept, those whose play began last.
    static let limit = RunningPlay.leftKept
    /// So many stretches heard ahead of the place are kept, the nearest.
    static let stretchesKept = 10

    /// The moment of the stand the play began at.
    var beganMs: Double
    /// The seconds heard since.
    var heard: Double
    /// What sounded here ahead of the place, in whole seconds: an echo of it
    /// is no place of another device.
    var sounded: [ClosedRange<Double>] = []

    init(beganMs: Double, heard: Double, sounded: [ClosedRange<Double>] = []) {
        self.beganMs = beganMs
        self.heard = heard
        self.sounded = sounded
    }

    /// The stored form: the moment, the seconds heard, and two numbers for
    /// each stretch.
    var stored: [Double] { [beganMs, heard] + sounded.flatMap { [$0.lowerBound, $0.upperBound] } }

    /// Nil for a value that is no such row, which then says nothing.
    init?(stored: Any) {
        guard let numbers = stored as? [Double], numbers.count >= 2, numbers.count.isMultiple(of: 2),
              numbers.allSatisfy(\.isFinite), numbers[0] > 0, (0..<RunningPlay.ownPlaceAfter).contains(numbers[1]) else { return nil }
        self.init(beganMs: numbers[0], heard: numbers[1])
        for index in stride(from: 2, to: numbers.count, by: 2) {
            guard numbers[index] <= numbers[index + 1] else { return nil }
            sounded.append(numbers[index]...numbers[index + 1])
        }
    }

    /// The stretches of `seconds` that lie ahead of `place`.
    static func stretches(of seconds: Set<Double>, ahead place: Double) -> [ClosedRange<Double>] {
        var out: [ClosedRange<Double>] = []
        for second in seconds.filter({ $0 > place }).sorted() {
            if let last = out.last, second <= last.upperBound + 1 {
                out[out.count - 1] = last.lowerBound...second
            } else if out.count == stretchesKept {
                break
            } else {
                out.append(second...second)
            }
        }
        return out
    }

    // MARK: The table

    /// A read and its write are one step: a play is told on the main actor
    /// and off it.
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

    /// Keeps the row of a title, or none. Past the limit those whose play
    /// began first go, one that does not read before them.
    static func keep(_ row: RunningPlayRow?, of itemId: String, in defaults: UserDefaults = AppStorageKeys.store) {
        step.withLock { _ in
            var table = Self.table(in: defaults)
            guard row != nil || table[itemId] != nil else { return }
            table[itemId] = row?.stored
            if table.count > limit {
                let began = table.mapValues { RunningPlayRow(stored: $0)?.beganMs ?? 0 }
                for id in table.keys.sorted(by: { began[$0] ?? 0 < began[$1] ?? 0 }).prefix(table.count - limit) { table[id] = nil }
            }
            write(table, in: defaults)
        }
    }

    /// The rows `travels` names, as they rest with the stands of an account.
    static func resting(where travels: (String) -> Bool, in defaults: UserDefaults) -> [String: [Double]] {
        all(in: defaults).filter { travels($0.key) }.mapValues(\.stored)
    }

    /// Another account owns the stands: its rows take the place of those
    /// `travels` names.
    static func replace(with incoming: [String: [Double]], where travels: (String) -> Bool, in defaults: UserDefaults) {
        step.withLock { _ in
            let before = Self.table(in: defaults)
            let kept = before.filter { !travels($0.key) }
            guard kept.count < before.count || !incoming.isEmpty else { return }
            write(kept.merging(incoming) { $1 }, in: defaults)
        }
    }
}
