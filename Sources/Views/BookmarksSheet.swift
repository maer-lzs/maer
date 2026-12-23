// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import SwiftUI

/// Bookmarks of the current book: save the current position (with title), list
/// with jump on tap and delete on swipe. Server-side via the ABS bookmark API.
/// Only available online (no offline queueing).
struct BookmarksSheet: View {
    @ObservedObject var viewModel: PlayerViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var bookmarks: [ABSBookmark] = []
    @State private var isLoading = true
    /// True when the list comes from the offline cache (+ pending ops)
    /// instead of a fresh server response.
    @State private var isOfflineView = false
    /// Whether the last read was answered, and whether an earlier answer is
    /// kept here: without both, an empty list is no news about the book.
    @State private var answered = true
    @State private var kept = true
    @State private var showTitleAlert = false
    @State private var newTitle = ""
    /// Captured when the alert opens. Playback may continue meanwhile.
    @State private var pendingTime: Double = 0

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button {
                        pendingTime = viewModel.currentTime
                        newTitle = defaultTitle(for: pendingTime)
                        showTitleAlert = true
                    } label: {
                        Label {
                            // The position moves with the time: its own leaf.
                            PlaybackTimeReader(clock: viewModel.clock) { time in
                                Text("Bookmark Current Position (\(formatted(time)))")
                            }
                        } icon: {
                            Image(systemName: "bookmark.fill")
                                .foregroundStyle(AppTheme.accent)
                        }
                    }
                }

                Section {
                    if isLoading {
                        ProgressView().frame(maxWidth: .infinity)
                    } else if bookmarks.isEmpty {
                        switch BookmarkSheetState.empty(answered: answered, kept: kept) {
                        case .none: Text("No bookmarks yet.").foregroundStyle(.secondary)
                        case .unknown: LoadFailedView(form: .row) { Task { await reload() } }
                        }
                    } else {
                        ForEach(bookmarks) { bookmark in
                            Button {
                                Task { await viewModel.seek(to: bookmark.time) }
                                dismiss()
                            } label: {
                                HStack {
                                    Text(formatted(bookmark.time))
                                        .font(.subheadline.bold())
                                        .monospacedDigit()
                                        .foregroundStyle(AppTheme.accent)
                                    Text(bookmark.title)
                                        .lineLimit(1)
                                        .foregroundStyle(.primary)
                                }
                            }
                        }
                        .onDelete { offsets in
                            // What was swiped, read now: a reload before
                            // the task runs would move the indexes.
                            let swiped = offsets.map { bookmarks[$0] }
                            Task { await delete(swiped) }
                        }
                    }
                } footer: {
                    if isOfflineView {
                        Text("Offline. Changes will be synced later.")
                    }
                }
            }
            .navigationTitle("Bookmarks")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .softTopScrollEdge()
        .task { await reload() }
        .alert("New Bookmark", isPresented: $showTitleAlert) {
            TextField("Title", text: $newTitle)
            Button("Save") {
                Task { await create() }
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    /// The chapter the player names at that time, else the time.
    func defaultTitle(for time: Double) -> String {
        BookmarkTitle.suggested(at: time, chapters: viewModel.chapters)
    }

    private func formatted(_ seconds: Double) -> String {
        ClockText.position(seconds)
    }

    private func reload() async {
        guard let itemId = viewModel.item?.id else { return }
        isLoading = true
        // Try pending items first so the server list includes them.
        await BookmarkQueue.shared.flush(provider: viewModel.provider)
        do {
            let fresh = try await viewModel.provider.fetchBookmarks(itemId: itemId)
            // The answer may be the one of a user who left meanwhile.
            guard !viewModel.isOfAnotherAccount else { throw SignInLeft() }
            BookmarkQueue.shared.cache(fresh, forItemId: itemId)
            isOfflineView = false
            answered = true
        } catch {
            answered = false
            // Offline only without an answer: a server that answered with an
            // error is reachable, and its refusal is no lost connection.
            isOfflineView = BookmarkSheetState.offline(status: (error as? ReportedStatus)?.reportedStatus)
        }
        kept = BookmarkQueue.shared.holdsList(forItemId: itemId)
        // Effective view = last known server list + still-pending ops.
        bookmarks = BookmarkQueue.shared.effectiveBookmarks(forItemId: itemId)
        isLoading = false
    }

    private func create() async {
        guard let itemId = viewModel.item?.id else { return }
        let raw = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = raw.isEmpty ? formatted(pendingTime) : raw
        let queue = BookmarkQueue.shared
        // Whose it is, before the request: another person may sign in then.
        let made = queue.named(.create(itemId: itemId, time: pendingTime, title: title))
        do {
            try await viewModel.provider.createBookmark(itemId: itemId, time: pendingTime, title: title)
            await reload()
        } catch {
            // Offline/server error: queue it and show it optimistically.
            queue.enqueue(made, after: error)
            bookmarks = queue.effectiveBookmarks(forItemId: itemId)
            isOfflineView = BookmarkSheetState.offline(status: (error as? ReportedStatus)?.reportedStatus)
        }
    }

    private func delete(_ toDelete: [ABSBookmark]) async {
        guard let itemId = viewModel.item?.id else { return }
        let queue = BookmarkQueue.shared
        // Each delete waits for its answer; another account may sign in then.
        for bookmark in toDelete {
            guard !viewModel.isOfAnotherAccount else { break }
            // A bookmark the server refused lives on this device only: it
            // goes here, and the server, which never held it, is not asked.
            if queue.forgetRefused(itemId: itemId, time: bookmark.time) { continue }
            let gone = queue.named(.delete(itemId: itemId, time: bookmark.time))
            do {
                try await viewModel.provider.deleteBookmark(itemId: itemId, time: bookmark.time)
                // The server took it: the sheet is online, and the list comes
                // from the server, not from an old cache that still holds it.
                isOfflineView = BookmarkSheetState.offlineAfterDelete(succeeded: true, wasOffline: isOfflineView)
            } catch {
                queue.enqueue(gone, after: error)
                isOfflineView = BookmarkSheetState.offline(status: (error as? ReportedStatus)?.reportedStatus)
            }
        }
        if isOfflineView {
            // Effective view filters the queued deletes out of the cached list.
            bookmarks = queue.effectiveBookmarks(forItemId: itemId)
        } else {
            await reload()
        }
    }
}
