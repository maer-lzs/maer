// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import OSLog

/// One writer at a time over every store's blob: `store` reads it whole,
/// changes it and writes it whole, and a key is written from more than one
/// actor (the shelf stock from the loader and the catalogue clients).
/// Without the lock the later write dropped the other's answer. An
/// `NSLock`, because this file is in the source check that builds on Linux.
nonisolated private let resolutionWrites = NSLock()

/// The ONE mechanism behind "resolve a missing piece of
/// metadata lazily and remember it". Feed artwork, LibriVox
/// runtimes, and whatever comes next. Session cache plus a persisted one,
/// TTL per outcome, and the rule that cost us every radio logo once
/// built in rather than re-decided per service:
///
/// **A failed lookup is not a finding.** Only a clean run may be written
/// down. Negative or positive. Callers pass their outcome explicitly, so
/// "no answer" can never masquerade as "nothing there".
nonisolated struct ResolutionCacheStore<Value: Codable & Sendable>: Sendable {
    /// What a lookup produced. `failed` is deliberately NOT storable.
    enum Outcome {
        case found(Value)
        /// Ran cleanly, the source has nothing.
        case absent
        case failed
    }

    struct Stored: Codable {
        var value: Value?
        var resolvedAt: Double
        /// The FINGERPRINT of the rule this value came from.
        ///
        /// A cached result only holds while the rule that produced it holds.
        /// The day store of the genre shelves was filed under the shelf name
        /// alone. When the terms were exchanged, it kept answering with the
        /// OLD rule for up to twenty-four hours, and after an update every
        /// user would see the old shelves for a day.
        ///
        /// With the fingerprint in the entry, a value of the old rule is
        /// simply not findable after a change. Automatically, without anyone
        /// having to think of clearing it. A generation counter would be the
        /// weaker form, because it relies on nobody forgetting it.
        var rule: String?
    }

    let key: String
    let positiveTTL: TimeInterval
    let negativeTTL: TimeInterval
    /// Whether an entry expires at the DAY CHANGE instead of after a rolling
    /// span, measured on the same day index the shelf rotation uses.
    ///
    /// The shelves mix themselves anew each day. A store that holds longer
    /// than the mixture freezes it, and a rolling span would be a SECOND
    /// clock beside the rotation: an entry written at 23:50 would still
    /// answer at 23:40 the next day, with yesterday's page. One clock, so
    /// the two cannot drift apart.
    let dayBound: Bool

    init(key: String, positiveTTL: TimeInterval = 30 * 24 * 3600,
         negativeTTL: TimeInterval = 7 * 24 * 3600, dayBound: Bool = false) {
        self.key = key
        self.positiveTTL = positiveTTL
        self.negativeTTL = negativeTTL
        self.dayBound = dayBound
    }

    /// Whether an entry belongs to the day that is being asked about.
    private func sameDay(_ resolvedAt: Double, as now: Date) -> Bool {
        CatalogRotation.dayIndex(on: Date(timeIntervalSince1970: resolvedAt))
            == CatalogRotation.dayIndex(on: now)
    }

    /// Entries still within their TTL, ready for the session cache.
    ///
    /// `rule` yields, per entry, the fingerprint of the rule that holds
    /// TODAY. An entry whose fingerprint does not match is skipped: it is the
    /// answer of a rule that no longer exists. A caller without a rule
    /// (`nil`) gets the previous behaviour.
    func load(defaults: UserDefaults = AppStorageKeys.store, now: Date = Date(),
              rule: ((String) -> String)? = nil) -> [String: Value?] {
        guard let data = defaults.data(forKey: key) else { return [:] }
        let stored: [String: Stored]
        do {
            stored = try JSONDecoder().decode([String: Stored].self, from: data)
        } catch {
            // A cache: what does not read is asked again.
            Logger.library.notice("CACHE \(key, privacy: .public) does not read: \(FailureReason.of(error), privacy: .public)")
            return [:]
        }
        let nowSeconds = now.timeIntervalSince1970
        var out: [String: Value?] = [:]
        for (id, entry) in stored {
            if dayBound {
                guard sameDay(entry.resolvedAt, as: now) else { continue }
            } else {
                let ttl = entry.value == nil ? negativeTTL : positiveTTL
                guard nowSeconds - entry.resolvedAt <= ttl else { continue }
            }
            if let rule, entry.rule != rule(id) { continue }
            out[id] = entry.value
        }
        return out
    }

    /// Writes an outcome. Returns whether anything was stored. `failed`
    /// never is, which is the whole point of this type.
    @discardableResult
    func store(_ outcome: Outcome, for id: String, rule: String? = nil,
               defaults: UserDefaults = AppStorageKeys.store, now: Date = Date()) -> Bool {
        let value: Value?
        switch outcome {
        case .found(let found): value = found
        case .absent: value = nil
        case .failed: return false
        }
        resolutionWrites.lock()
        defer { resolutionWrites.unlock() }
        return {
            var stored: [String: Stored] = [:]
            if let data = defaults.data(forKey: key) {
                do {
                    stored = try JSONDecoder().decode([String: Stored].self, from: data)
                } catch {
                    // A cache: what does not read is asked again, and the write starts it anew.
                    Logger.library.notice("RESOLUTION cache does not read, starts anew: \(FailureReason.of(error), privacy: .public)")
                }
            }
            // A day-bound store throws out what no longer answers. Without this
            // the blob would carry every past day and every past rule forever:
            // reading skips them, writing never touched them, and nothing else
            // ever removes them.
            // A rolling span the same: what lies past its span goes, or the
            // blob grew with every id the store ever answered.
            if dayBound {
                stored = stored.filter { sameDay($0.value.resolvedAt, as: now) }
            } else {
                let nowSeconds = now.timeIntervalSince1970
                stored = stored.filter { nowSeconds - $0.value.resolvedAt <= ($0.value.value == nil ? negativeTTL : positiveTTL) }
            }
            stored[id] = Stored(value: value, resolvedAt: now.timeIntervalSince1970, rule: rule)
            guard let data = try? JSONEncoder().encode(stored) else { return false }
            defaults.set(data, forKey: key)
            return true
        }()
    }
}
