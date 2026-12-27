// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import SwiftUI

/// The chronological listen history over the show-independent
/// PodcastListenLog. Newest play first, tombstones (marked unplayed)
/// hidden. A row taps into the episode WHEN it still resolves (subscribed
/// feed still carries the guid); an unresolvable one renders plain. The
/// log outlives unsubscribes by design, no false affordance.
struct PodcastHistoryView: View {
    @Environment(\.itemRouter) private var router
    @ObservedObject var playerCoordinator: PlayerCoordinator
    /// The shows of a server arrive after the page: a row opens once its
    /// episode is known.
    @ObservedObject private var recomputeScope = PodcastsRecomputeScope.shared
    @State private var entries: [PodcastListenLog.Entry] = []
    @State private var loaded = false
    /// The rows could not be read: said, not shown as empty.
    @State private var unread = false

    var body: some View {
        Group {
            switch ListenHistoryScreen.face(unread: unread, loaded: loaded, isEmpty: entries.isEmpty) {
            case .unreadable:
                EmptyStateView("Listening History", systemImage: "exclamationmark.triangle",
                               description: Text("Your listening history cannot be read right now. It is not deleted. Open this page again later."))
            case .empty:
                EmptyStateView("No listening history yet", systemImage: "checkmark.circle",
                               description: Text("Episodes you finish appear here, even after you unsubscribe from a show."))
            case .rows:
                List(entries, id: \.guid) { entry in
                    row(entry)
                }
                .listStyle(.plain)
            }
        }
        .navigationTitle(Text("Listening History"))
        .navigationBarTitleDisplayMode(.large)
        // The read comes first: it tries rows again that could not be read.
        .onAppear {
            let log = PodcastListenLog.shared
            entries = log.history()
            unread = log.rowsUnread
            loaded = true
        }
    }

    /// Whether the episode page has something to show for this id, from
    /// whichever source holds it.
    static func opens(_ id: String, router: ItemRouter) -> Bool {
        router.item(id) != nil
    }

    @ViewBuilder
    private func row(_ entry: PodcastListenLog.Entry) -> some View {
        if Self.opens(entry.guid, router: router) {
            NavigationLink(value: PodcastRoute.episode(itemId: entry.guid)) {
                rowContent(entry)
            }
        } else {
            rowContent(entry)
        }
    }

    private func rowContent(_ entry: PodcastListenLog.Entry) -> some View {
        HistoryRow(title: entry.episodeTitle, subtitle: entry.showTitle, date: PodcastListenLog.shownDate(entry))
    }
}
