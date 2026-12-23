// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Combine
import Foundation

/// The cached answer of the line that names what plays next. Cached on
/// purpose: computing the cascade in a body would put a subscription scan
/// on the main actor every time the body runs. It is read again when the
/// lists, the context or the progress of an episode change, and when the
/// view asks (`follow`).
@MainActor
final class UpNextLine: ObservableObject {
    @Published private(set) var item: LibraryItem?
    private var preview: () -> LibraryItem? = { nil }
    private var changes: AnyCancellable?

    init(orders: PlayQueue = .shared, context: PlaybackContext = .shared, progress: PodcastProgressStore = .shared) {
        // Each says so before it changes, so the line reads a turn later.
        changes = Publishers.MergeMany([
            orders.objectWillChange.map { _ in () }.eraseToAnyPublisher(),
            context.objectWillChange.map { _ in () }.eraseToAnyPublisher(),
            progress.objectWillChange.map { _ in () }.eraseToAnyPublisher(),
        ])
        .receive(on: RunLoop.main)
        .sink { [weak self] _ in self?.read() }
    }

    /// Reads now, and from here on by this answer.
    func follow(_ preview: @escaping () -> LibraryItem?) {
        self.preview = preview
        read()
    }

    private func read() { item = preview() }
}
