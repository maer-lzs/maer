// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import SwiftUI

/// Lyrics panel in the player. Synced lyrics get a live highlight that
/// follows playback (auto-scrolling) and tap-to-seek; unsynced lyrics render
/// as static text.
struct LyricsPanel: View {
    let lyrics: SongLyrics
    /// The transcript panel reuses this SAME surface. Only the title
    /// differs. One synced-text idiom.
    var title: LocalizedStringKey = "Lyrics"
    /// Absolute start of the current song within the album item. Line
    /// timestamps are relative to the song.
    let songStart: Double
    @ObservedObject var viewModel: PlayerViewModel
    @Environment(\.dismiss) private var dismiss

    /// Index of the line currently being sung (synced only).
    private func activeIndex(at time: Double) -> Int? {
        guard lyrics.synced else { return nil }
        let now = time - songStart
        var active: Int?
        for (index, line) in lyrics.lines.enumerated() {
            guard let start = line.start else { continue }
            if start <= now { active = index } else { break }
        }
        return active
    }

    /// The whole panel follows the time (the line that is sung, the scroll
    /// to it), so it observes the clock.
    var body: some View {
        PlaybackTimeReader(clock: viewModel.clock) { time in
            panel(activeIndex: activeIndex(at: time))
        }
    }

    private func panel(activeIndex: Int?) -> some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        ForEach(Array(lyrics.lines.enumerated()), id: \.offset) { index, line in
                            Text(line.text)
                                .font(.title3.weight(index == activeIndex ? .bold : .regular))
                                .foregroundStyle(index == activeIndex ? .primary : .secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                                .id(index)
                                .onTapGesture {
                                    guard lyrics.synced, let start = line.start else { return }
                                    Task { await viewModel.seek(to: songStart + start) }
                                }
                                // A timed line is a button to VoiceOver, and
                                // the one being sung is the chosen one.
                                .accessibilityAddTraits(lyrics.synced && line.start != nil ? .isButton : [])
                                .accessibilityAddTraits(index == activeIndex ? .isSelected : [])
                        }
                    }
                    .padding()
                }
                .onChange(of: activeIndex) { _, index in
                    guard let index else { return }
                    withAnimation(.easeInOut(duration: 0.3)) {
                        proxy.scrollTo(index, anchor: .center)
                    }
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .softTopScrollEdge()
    }
}
