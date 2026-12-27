// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import SwiftUI

/// The listening history of one family (books in the books tab, songs in
/// the music tab), newest first, in the row of the episode history. One
/// continuous list, no limit, no button, no loading steps: the page sorts
/// off the main thread and reads there when nothing read the rows before
/// (`ListenHistory.historyOffMain`, which names where that is not so), and
/// the list draws only the rows on screen.
struct ListenHistoryScreen: View {
    let family: ListenHistory.Family
    @State private var entries: [ListenHistory.Entry] = []
    @State private var loaded = false
    /// The revision the page was read at: an appearance alone reads nothing
    /// again, a listening event does.
    @State private var readAt: Int?
    /// The rows could not be read: said, not shown as empty.
    @State private var unread = false
    /// Every listening event reads the page again.
    @ObservedObject private var revision = ListeningRevision.shared
    /// The sentence of a row that could not open; the alert says it.
    @State private var openFailure: String?
    /// The tap on its way: another tap or leaving the page ends it.
    @State private var opening: Task<Void, Never>?

    var body: some View {
        Group {
            switch Self.face(unread: unread, loaded: loaded, isEmpty: entries.isEmpty) {
            case .unreadable:
                EmptyStateView("Listening History", systemImage: "exclamationmark.triangle",
                               description: Text("Your listening history cannot be read right now. It is not deleted. Open this page again later."))
            case .empty:
                EmptyStateView("No listening history yet", systemImage: "checkmark.circle",
                               description: family == .book
                                   ? Text("Books you finish appear here.")
                                   : Text("Songs you listen to appear here."))
            case .rows:
                // Every row opens its target: the book, or the song's album
                // (`ListenHistoryOpen`); one that cannot says why.
                List(entries, id: \.id) { entry in
                    Button {
                        opening?.cancel()
                        opening = Task { await open(entry) }
                    } label: {
                        HistoryRow(title: entry.title, subtitle: entry.subtitle, date: ListenHistory.shownDate(entry))
                    }
                    .foregroundStyle(.primary)
                }
                .listStyle(.plain)
            }
        }
        .sentenceAlert($openFailure)
        .onDisappear { opening?.cancel() }
        .navigationTitle(Text("Listening History"))
        .navigationBarTitleDisplayMode(.large)
        // Read and sorted off the main thread, at the opening and at every
        // listening event.
        .task(id: revision.value) {
            guard readAt != revision.value else { return }
            let asked = revision.value
            let history = ListenHistory.shared
            let read = await history.historyOffMain(family)
            // A read cut off by a page above reads again on the return.
            guard !Task.isCancelled else { return }
            readAt = asked
            entries = read
            unread = history.rowsUnread
            loaded = true
        }
    }

    nonisolated enum Face {
        case unreadable, empty, rows
    }

    /// What the page shows: rows that could not be read are said, never
    /// shown as empty, and nothing is called empty before the first read.
    nonisolated static func face(unread: Bool, loaded: Bool, isEmpty: Bool) -> Face {
        if unread { return .unreadable }
        return loaded && isEmpty ? .empty : .rows
    }

    private func open(_ entry: ListenHistory.Entry) async {
        openFailure = ListenHistoryOpen.sentence(for: await ListenHistoryOpen.open(entry))
    }
}
