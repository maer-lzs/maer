// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import SwiftUI
import Combine

/// The queue as a modal sheet. THE player-queue entry surface (full-player
/// button + mini-player long-press share this ONE wrapper). Its own
/// NavigationStack carries the title and the Edit/Clear toolbar; presented as a
/// sheet it is reachable from every tab and above any pushed detail page.
struct PlayQueueSheet: View {
    @ObservedObject var playerCoordinator: PlayerCoordinator

    /// The queue lives INSIDE a sheet, so the root's playlist host cannot
    /// present over it. This hierarchy carries its own.
    @State private var playlistHost = UUID()

    var body: some View {
        NavigationStack {
            PlayQueueView(playerCoordinator: playerCoordinator)
        }
        .softTopScrollEdge()
        .presentationDragIndicator(.visible)
        .playlistDialogs(id: playlistHost)
    }
}

/// The rows of a list of ids that may name one twice (a playlist with the
/// same song twice). Pure.
nonisolated enum QueueRows {
    struct Row: Identifiable, Equatable {
        let id: String
        let itemId: String
    }

    static func of(_ ids: [String]) -> [Row] {
        var seen: [String: Int] = [:]
        return ids.map { id in
            seen[id, default: 0] += 1
            return Row(id: "\(seen[id] ?? 1) \(id)", itemId: id)
        }
    }
}

/// Reorderable global "Up Next" page across ALL media types: reorder
/// (`.onMove`/EditButton), swipe to remove, tap a row to play it (and remove it
/// from the queue). Rows render uniformly via `PlayQueueRow`.
struct PlayQueueView: View {
    @Environment(\.itemRouter) private var router
    @ObservedObject var playerCoordinator: PlayerCoordinator
    @Environment(\.playlistHost) private var playlistHost
    @ObservedObject private var queue = PlayQueue.shared

    @ObservedObject private var context = PlaybackContext.shared

    var body: some View {
        List {
            ForEach(queue.shownIds, id: \.self) { id in
                // A cache miss must not blank the row: an on-demand id after
                // a cold start resolves by fetching its detail and fills in,
                // and an entry that cannot play here says why. No entry of
                // the queue is ever left out.
                if let item = router.item(id) {
                    PlayQueueRow(item: item, playerCoordinator: playerCoordinator)
                        .listRowInsets(EdgeInsets(top: 4, leading: 12, bottom: 4, trailing: 12))
                } else if let stub = router.playable(id) {
                    PlayQueueRow(item: stub, playerCoordinator: playerCoordinator)
                        .listRowInsets(EdgeInsets(top: 4, leading: 12, bottom: 4, trailing: 12))
                        .task {
                            // Fills the source's session cache; the store
                            // publish re-renders the row with its real title.
                            // Only an on-demand id resolves this way (a
                            // catalogue id, a music server song with its
                            // server here); any other id would send a request
                            // for a row it cannot fill.
                            guard SyncCarried.resolvesOnDemand(
                                id, sourceConfigured: router.provider(id).isAvailable) else { return }
                            // The row stays a moment before it asks (`TileDwell`).
                            // bearable, because a row that could not fill stays the stub it was and asks again when it shows.
                            _ = try? await TileDwell.standing {
                                try await LookupOccasion.automatic {
                                    try await router.provider(id).fetchItemDetail(itemId: id)
                                }
                            }
                            queue.objectWillChange.send()
                        }
                } else if let reason = router.resolve(id, nil).reason {
                    // Swipe removes it like any row; the advance skips it.
                    Text(MaerPlaylistPage.reasonText(reason))
                        .font(.caption).foregroundStyle(.secondary)
                        .listRowInsets(EdgeInsets(top: 4, leading: 12, bottom: 4, trailing: 12))
                        .accessibilityIdentifier("play-queue-unavailable-row")
                }
            }
            .onMove { queue.move(shownFrom: $0, to: $1) }
            .onDelete { offsets in
                offsets.map { queue.shownIds[$0] }.forEach { queue.remove($0) }
            }
            // The CONTEXT below the orders: what keeps playing after them,
            // and where it comes from. A display of the truth (the advance
            // rule reads the same lists in the same order); not orderable,
            // not part of the plan; a new start replaces it.
            if !context.shownIds.isEmpty {
                Section {
                    ForEach(QueueRows.of(context.shownIds)) { row in
                        if let item = router.item(row.itemId)
                            ?? router.playable(row.itemId) {
                            PlayQueueRow(item: item, playerCoordinator: playerCoordinator)
                                .listRowInsets(EdgeInsets(top: 4, leading: 12, bottom: 4, trailing: 12))
                        }
                    }
                } header: {
                    if let source = context.sourceTitle {
                        Text("Continuing from \(source)")
                    } else {
                        Text("Continuing")
                    }
                }
                .accessibilityIdentifier("play-queue-context-section")
            }
        }
        .listStyle(.plain)
        // Sheet-only since the player became the queue's home: no floating
        // bottom bar inside a sheet (no clearance), and reporting scroll from
        // here would collapse the bar BEHIND the sheet (no reporting).
        // Locale-independent handle for the UI-test harness.
        .accessibilityIdentifier("play-queue-list")
        .navigationTitle("Up Next")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    // The most obvious way to build a playlist. Instead of
                    // searching every title again one by one. Runs through the
                    // ONE create dialog, so a queued ALBUM lands as its songs
                    // here too.
                    PlaylistPresenter.shared.askToCreate(place: .device,
                                                         ids: queue.shownIds,
                                                         host: playlistHost)
                } label: { Image(systemName: "text.badge.plus") }
                .accessibilityLabel(Text("Save as Playlist"))
                .accessibilityIdentifier("queue-save-as-playlist")
                .disabled(queue.shownIds.isEmpty)
            }
        }
        .toolbar {
            if !queue.isEmpty {
                ToolbarItem(placement: .topBarTrailing) { EditButton() }
                ToolbarItem(placement: .topBarLeading) {
                    Button("Clear", role: .destructive) { queue.clear() }
                }
            }
        }
        .overlay {
            if queue.isEmpty && context.isEmpty {
                EmptyStateView(
                    "Nothing up next",
                    systemImage: "text.line.first.and.arrowtriangle.forward",
                    description: Text("Add episodes with Play Next or Play Last.")
                )
            }
        }
    }
}
