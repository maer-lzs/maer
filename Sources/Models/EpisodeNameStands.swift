// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// The stands of a document whose episodes may stand under two names.
nonisolated extension EpisodeNames {
    /// The document under the ids of this device. Where an episode stands
    /// under its id and its outward name, the later moment counts, and at
    /// the same moment the outward name, whichever place is further: every
    /// device then reads the same, and a tie never moves the name's entry.
    /// A name without its episode here is left out; it stays in the document.
    func stands(_ document: [String: [Double]]) -> [String: [Double]] {
        guard !named.isEmpty else { return document }
        var out = document.filter { !isOutward($0.key) }
        for (name, entry) in document where isOutward(name) && !isUnknown(name) {
            let id = own(name)
            guard let open = out[id] else { out[id] = entry; continue }
            let openIsLater = (ProgressMark.timestamp(open) ?? -1) > (ProgressMark.timestamp(entry) ?? -1)
            out[id] = openIsLater ? Self.carrying(open, from: entry) : Self.carrying(entry, from: open)
        }
        return out
    }

    /// The winner's place and moment and who heard it (`StandPerson`); the
    /// length and the form survive from either side, as in every merge of
    /// stands.
    private static func carrying(_ winner: [Double], from loser: [Double]) -> [Double] {
        guard winner.count >= 2 else { return loser }
        return ProgressMark.advancing(loser, position: winner[0], duration: ProgressMark.markedDuration(winner) ?? 0,
                                      nowMs: winner[1], form: ProgressMark.markedForm(winner), person: StandPerson.number(in: winner))
    }

    /// Stands on their way out, under the names the document holds.
    func written(_ stands: [String: [Double]]) -> [String: [Double]] {
        guard !named.isEmpty else { return stands }
        return Dictionary(stands.map { (written($0.key), $0.value) }, uniquingKeysWith: { ListeningStore.newer($0, $1) })
    }

    /// Every entry of the document that belongs to one of these ids.
    func entries(of ids: Set<String>, in document: some Sequence<String>) -> Set<String> {
        guard !named.isEmpty, !ids.isEmpty else { return ids }
        return Set(document.filter { ids.contains(own($0)) })
    }

    /// Stands that wait to go out, against the document they go into: one
    /// whose episode stands there under its outward name takes that name.
    static func settled(_ waiting: [String: [Double]], in document: [String: [Double]]) -> [String: [Double]] {
        guard !waiting.isEmpty else { return waiting }
        let names = EpisodeNames(document: document.keys, known: { [] })
        guard !names.named.isEmpty else { return waiting }
        var out = waiting
        for (id, entry) in waiting {
            let name = names.written(id)
            guard name != id else { continue }
            out[id] = nil
            // Only over something older, there or among what waits.
            let held = [document[name], out[name]].compactMap { $0 }.max { (ProgressMark.timestamp($0) ?? -1) < (ProgressMark.timestamp($1) ?? -1) }
            guard (ProgressMark.timestamp(entry) ?? -1) > (ProgressMark.timestamp(held) ?? -1) else { continue }
            out[name] = held.map { carrying(entry, from: $0) } ?? entry
        }
        return out
    }
}
