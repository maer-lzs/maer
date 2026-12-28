// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import SwiftUI

/// The switches of the catalogue sources, watched: the settings lie over an
/// open page, so it hears both ways of its switch without appearing again.
struct CatalogSourceSwitches: DynamicProperty {
    @AppStorage(ExternalSources.librivox.storageKey, store: AppStorageKeys.store) private var librivox = true
    @AppStorage(ExternalSources.gutenberg.storageKey, store: AppStorageKeys.store) private var gutenberg = true
    @AppStorage(ExternalSources.internetArchive.storageKey, store: AppStorageKeys.store) private var internetArchive = true

    /// The answer of `CatalogSource.isAllowed`, redrawn when it changes.
    func isOn(_ source: CatalogSource) -> Bool {
        switch source {
        case .oerr, .independents: true
        case .librivox: librivox
        case .gutenberg: gutenberg
        case .archiveBooks, .oldTimeRadio: internetArchive
        }
    }
}

extension View {
    /// The load of a catalogue page, run when the page appears and when the
    /// switch of its source turns. Each run waits until the one before it has
    /// ended: a cancelled load still holds the page's "loading", and the next
    /// one would take that for a load under way and never start.
    /// `load` hears whether the source was switched on under the open page.
    func loads(whileOn isOn: Bool, _ load: @escaping (_ turnedOn: Bool) async -> Void) -> some View {
        modifier(SourceLoad(isOn: isOn, load: load))
    }

    /// Asks again once `source` is switched on. The settings lie over a page
    /// that said its source is off: it does not appear anew when they close.
    @ViewBuilder
    func asksAgain(whenOn source: ExternalSource?, _ ask: @escaping () -> Void) -> some View {
        if let source {
            modifier(AskWhenOn(source: source, ask: ask))
        } else {
            self
        }
    }
}

private struct AskWhenOn: ViewModifier {
    @AppStorage private var isOn: Bool
    let ask: () -> Void

    init(source: ExternalSource, ask: @escaping () -> Void) {
        _isOn = AppStorage(wrappedValue: true, source.storageKey, store: AppStorageKeys.store)
        self.ask = ask
    }

    func body(content: Content) -> some View {
        content.onChange(of: isOn) { _, isOn in if isOn { ask() } }
    }
}

private struct SourceLoad: ViewModifier {
    let isOn: Bool
    let load: (_ turnedOn: Bool) async -> Void
    @State private var last: Task<Void, Never>?
    /// The switch as the last run found it.
    @State private var seen: Bool?

    func body(content: Content) -> some View {
        content.task(id: isOn) {
            let before = last, turnedOn = isOn && seen == false
            seen = isOn
            let run = Task {
                await before?.value
                guard !Task.isCancelled else { return }
                await load(turnedOn)
            }
            last = run
            await withTaskCancellationHandler { await run.value } onCancel: { run.cancel() }
        }
    }
}
