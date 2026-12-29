// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// Under which addresses this device and the gpodder server held each feed at
/// the last round. The compared form (`GPodderVisibleSubscriptions.form`)
/// drops most of the query, so it can stand for two podcasts, and a removal
/// needs to know which of them went. Kept as hashes: an address may carry an
/// access.
nonisolated enum GPodderAddresses {
    /// Those of the addresses the server holds under one form that are surely
    /// the podcast meant, by the marks of its addresses
    /// (`GPodderUnsubscribe.place(of:)`). With no mark known they go only if
    /// they are one podcast and the form dropped nothing of the query that
    /// could tell it from another.
    static func sameFeed(_ held: [String], places: Set<String>) -> [String] {
        guard places.isEmpty else { return held.filter { places.contains(GPodderUnsubscribe.place(of: $0)) } }
        return Set(held.map(GPodderUnsubscribe.place)).count == 1 && !held.contains(where: formDropsQuery) ? held : []
    }

    private static func formDropsQuery(_ address: String) -> Bool {
        func parts(_ text: String) -> Int {
            text.firstIndex(of: "?").map { text[text.index(after: $0)...].split(separator: "&").count } ?? 0
        }
        return parts(PodcastIdentity.strictAddress(address)) > parts(PodcastIdentity.normalizeFeedURL(address))
    }

    /// The marks of the addresses these feeds had here, by form, together
    /// with those the person left (`left`).
    static func known(_ forms: Set<String>, left: [String: Set<String>]) -> [String: Set<String>] {
        let held = Dictionary(grouping: stored(), by: \.form)
        return Dictionary(uniqueKeysWithValues: forms.map { ($0, Set((held[key($0)] ?? []).map(\.place)).union(left[$0] ?? [])) })
    }

    /// Whether the server had only another address of this form than the one
    /// held here, at the last round that found the form there.
    static func isApart(_ form: String) -> Bool {
        AppStorageKeys.stringArray(AppStorageKeys.gpodderHeldApart)?.contains(key(form)) == true
    }

    /// After a round: the addresses `here`, and those of the `server` by
    /// form. A removal may wait for a second round, so a feed gone here keeps
    /// its marks, and one gone there its place among those apart, while the
    /// `state` of the rounds names it.
    static func note(here: [String], server: [String: [String]], state: Set<String>) {
        let places = Dictionary(grouping: here, by: GPodderVisibleSubscriptions.form).mapValues { Set($0.map(GPodderUnsubscribe.place)) }
        let named = Set(state.map(key)), present = Set(places.keys.map(key))
        let gone = stored().filter { !present.contains($0.form) && named.contains($0.form) }
        let held = places.flatMap { form, marks in marks.map { "\($0) \(key(form))" } } + gone.map { "\($0.place) \($0.form)" }
        let apart = places.filter { form, marks in
            server[form].map { marks.isDisjoint(with: $0.map(GPodderUnsubscribe.place)) } ?? (isApart(form) && state.contains(form))
        }
        AppStorageKeys.set(held.sorted(), for: AppStorageKeys.gpodderHeldAddresses)
        AppStorageKeys.set(apart.keys.map(key).sorted(), for: AppStorageKeys.gpodderHeldApart)
    }

    /// The account is another one, or none: what its server held is over.
    static func forget() {
        AppStorageKeys.remove(AppStorageKeys.gpodderHeldAddresses)
        AppStorageKeys.remove(AppStorageKeys.gpodderHeldApart)
    }

    private static func key(_ form: String) -> String { String(StableHash.fnv1a64(form), radix: 16) }

    private static func stored() -> [(place: String, form: String)] {
        (AppStorageKeys.stringArray(AppStorageKeys.gpodderHeldAddresses) ?? []).compactMap { entry in
            let parts = entry.split(separator: " ").map(String.init)
            return parts.count == 2 ? (parts[0], parts[1]) : nil
        }
    }
}
