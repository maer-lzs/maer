// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import SwiftUI

/// What the first fetch of a collection looks like FOR THE USER.
///
/// It is a surface, not a log line: the fetch runs once per collection and
/// takes measurable time, so it says that it runs, how far it is, and what
/// stands in its way. The surface itself keeps working meanwhile through the
/// day store, so this never blocks anything.
///
/// ONE component for every catalogue surface. A second wording would drift,
/// and the sentence is the same everywhere.
struct CatalogStockNotice: View {
    let state: CatalogStockService.State
    /// The collection in the user's words, for the sentence.
    let collection: String
    /// What the answer to the cellular question does. Absent means the
    /// surface does not offer it.
    var onAllowCellular: (() -> Void)?
    /// When the kept stock was last updated, where a line says it.
    var lastUpdated: Date?
    /// The kept file was found damaged (`CatalogStockService.savedIsDamaged`).
    var savedIsDamaged = false

    var body: some View {
        // Why it loads although a catalog was kept. That it loads is said
        // only while it does; without Wi-Fi it says what it waits for.
        if state.loadsAgain {
            line(icon: "arrow.clockwise", text: Text("The saved catalog is damaged. Mär is loading it again."))
        } else if savedIsDamaged, waitsForWiFi {
            line(icon: "arrow.clockwise", text: Text("The saved catalog is damaged. Mär will load it again on Wi-Fi."))
        }
        standing
    }

    private var waitsForWiFi: Bool {
        switch state {
        case .waitingForWiFi, .asksForCellular: true
        case .idle, .ready, .loading, .refreshing, .failed: false
        }
    }

    @ViewBuilder
    private var standing: some View {
        switch state {
        case .idle:
            EmptyView()
        case .ready:
            // A stock that is there is not news, unless its update was due a
            // day ago and has not come: then it says how old, quietly and
            // without a promise.
            if let lastUpdated {
                line(icon: "clock.arrow.circlepath",
                     text: Text("Last updated on \(lastUpdated.formatted(date: .abbreviated, time: .omitted))."))
            }
        case .asksForCellular(let megabytes, let overHotspot):
            // It ASKS instead of refusing, and it names the measured size so
            // the answer can be an informed one. A number in a question like
            // this may not be a guess.
            VStack(alignment: .leading, spacing: 6) {
                line(icon: "antenna.radiowaves.left.and.right",
                     text: Text(Self.question(collection: collection, megabytes: megabytes, overHotspot: overHotspot)))
                Button("Index over cellular") { onAllowCellular?() }
                    .font(.caption)
                    .padding(.horizontal)
            }
        case .waitingForWiFi:
            line(icon: "wifi.slash",
                 text: Text("\(collection) is indexed once on Wi-Fi. Only the directory, not the recordings."))
        case .loading(let done, let total, _):
            // It says INDEXING, because a directory is what is fetched: a
            // title list of a few megabytes, never the recordings. Someone
            // reading "loading 53,000 books" expects something else entirely.
            //
            // And it only names a number once one exists. A standing
            // "0 entries" while rows appear is worse than saying nothing
            // about the count.
            line(icon: "arrow.down.circle",
                 text: total > done && done > 0
                    ? Text("Indexing \(collection): \(done) of \(total) entries")
                    : (done > 0
                        ? Text("Indexing \(collection): \(done) entries")
                        : Text("Indexing \(collection)…")))
        case .refreshing:
            // The daily delta on a whole stock. Named as an update, not as
            // indexing: the collection is there, only what is new comes.
            line(icon: "arrow.triangle.2.circlepath",
                 text: Text("Updating \(collection)…"))
        case .failed:
            // A sentence someone can act on, and no code: the reason stands
            // in the log where it belongs.
            line(icon: "exclamationmark.triangle",
                 text: Text("\(collection) could not be indexed. It will be tried again."))
        }
    }

    /// The question before a fetch without Wi-Fi.
    nonisolated static func question(collection: String, megabytes: Int, overHotspot: Bool) -> LocalizedStringResource {
        overHotspot
            ? "A hotspot counts as cellular data. The download uses about \(megabytes) MB."
            : "\(collection) is not on Wi-Fi. Indexing it now uses about \(megabytes) MB of cellular data."
    }

    private func line(icon: String, text: Text) -> some View {
        Label { text } icon: { Image(systemName: icon) }
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.horizontal)
    }
}
