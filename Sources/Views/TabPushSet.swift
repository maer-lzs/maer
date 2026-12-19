// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// What pushes a value onto the path of one tab (`LibraryView`).
@MainActor protocol TabPusher {
    func push<Value: Hashable>(_ value: Value, to tab: MediaType)
}

/// The six push actions of one tab, each keyed by its tab
/// (`KeyedAction`): the same tab gives equal actions at every switch, so
/// the views that read them do not draw again.
@MainActor struct TabPushSet {
    let podcast: KeyedAction<PodcastRoute>
    let book: KeyedAction<String>
    let freeAudiobooks: KeyedAction<FreeAudiobooksRoute>
    let libraryList: KeyedAction<LibraryListRoute>
    let music: KeyedAction<MusicRoute>
    let radio: KeyedAction<RadioRoute>

    /// The key of every action of a tab.
    nonisolated static func key(_ tab: MediaType) -> String {
        "tab.\(tab.rawValue)"
    }

    init(tab: MediaType, pusher: any TabPusher) {
        let key = Self.key(tab)
        podcast = KeyedAction(key: key) { pusher.push($0, to: tab) }
        book = KeyedAction(key: key) { pusher.push($0, to: tab) }
        freeAudiobooks = KeyedAction(key: key) { pusher.push($0, to: tab) }
        libraryList = KeyedAction(key: key) { pusher.push($0, to: tab) }
        music = KeyedAction(key: key) { pusher.push($0, to: tab) }
        radio = KeyedAction(key: key) { pusher.push($0, to: tab) }
    }
}
