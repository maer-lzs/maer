// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import SwiftUI

/// Resolve a gpodder subscription conflict the mass-delete guard left blocked:
/// show the feeds that differ between THIS device and the SERVER and let the
/// user converge them deliberately (per feed or in bulk). Nothing is applied
/// until "Apply". Default pre-selection = UNION (keep everything, nothing lost).
struct GPodderConflictResolutionView: View {
    @Environment(\.dismiss) private var dismiss

    @State private var snapshot: GPodderSync.ConflictSnapshot?
    /// Per conflicting feed: keep it in the converged state? (default true = union)
    @State private var keep: [String: Bool] = [:]
    @State private var loading = true
    @State private var applying = false
    // Load and apply failures are semantically different
    // errors. One shared string made the full-screen load branch swallow the
    // conflict list after a failed Apply. Keep them as separate states.
    /// Snapshot could not be fetched. There IS no conflict list to show.
    @State private var loadErrorText: String?
    /// Apply failed. The list, selection and retry must STAY visible.
    @State private var applyErrorText: String?
    /// What Apply would do, held while the page asks: it removes
    /// subscriptions on this device, and the person confirms their number.
    @State private var asking: Asking?

    private struct Asking {
        let actions: GPodderConflictResolution.Actions
        let snapshot: GPodderSync.ConflictSnapshot
        let removed: Int
        let sync: GPodderSync
    }

    private var conflicts: (localOnly: [String], serverOnly: [String]) {
        guard let s = snapshot else { return ([], []) }
        return GPodderConflictResolution.conflictingFeeds(local: s.localNorms, server: s.serverNorms)
    }

    var body: some View {
        Form {
            // The feeds of either side, compared once per drawing; each read
            // of either side compared them again.
            let sides = conflicts
            let localOnly = sides.localOnly
            let serverOnly = sides.serverOnly
            let hasConflict = !localOnly.isEmpty || !serverOnly.isEmpty
            if loading {
                Section { WorkingLine("Loading subscriptions…") }
            } else if let loadErrorText {
                // The load-error branch must come BEFORE the no-conflict
                // branch. A failed snapshot (server unreachable) used to fall
                // into the green "No differences" path and read as "in sync".
                Section { Label(loadErrorText, systemImage: "xmark.octagon").foregroundStyle(.red) }
            } else if !hasConflict {
                Section {
                    Label("No differences. This device and the server already match.",
                          systemImage: "checkmark.circle")
                        .foregroundStyle(.green)
                }
            } else {
                // The titles of the subscribed shows by feed, once per
                // drawing; each row searched all subscriptions before.
                let titles = Self.titlesByFeed(PodcastSubscriptions.shared.shows)
                Section {
                    Button("Keep everything (union)") { setAll(localKeep: true, serverKeep: true) }
                    Button("Keep only this device's") { setAll(localKeep: true, serverKeep: false) }
                    Button("Keep only the server's") { setAll(localKeep: false, serverKeep: true) }
                } header: {
                    Text("Resolve all")
                } footer: {
                    Text("Choose per feed below, or set all at once. Nothing changes until you tap Apply.")
                }

                if !localOnly.isEmpty {
                    Section("Only on this device") {
                        ForEach(localOnly, id: \.self) { feed in
                            feedToggle(feed, raw: snapshot?.localRaw[feed], titles: titles)
                        }
                    }
                }
                if !serverOnly.isEmpty {
                    Section("Only on the server") {
                        ForEach(serverOnly, id: \.self) { feed in
                            feedToggle(feed, raw: snapshot?.serverRaw[feed], titles: titles)
                        }
                    }
                }

                if let applyErrorText {
                    Section { Label(applyErrorText, systemImage: "xmark.octagon").foregroundStyle(.red) }
                }

                Section {
                    Button {
                        Task { await apply() }
                    } label: {
                        HStack {
                            if applying { ProgressView() }
                            Text("Apply")
                        }
                    }
                    .disabled(applying)
                }
            }
        }
        .navigationTitle("Resolve Conflict")
        .navigationBarTitleDisplayMode(.inline)
        .bottomBarClearance()
        .task { await load() }
        .alert(Text("\(asking?.removed ?? 0) subscriptions on this device will be removed."),
               isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } })) {
            Button("Remove", role: .destructive) {
                guard let held = asking else { return }
                asking = nil
                Task { await commit(held.actions, snapshot: held.snapshot, sync: held.sync) }
            }
            .accessibilityIdentifier("gpodder-conflict-confirm")
            Button("Cancel", role: .cancel) { asking = nil }
        }
    }

    private func feedToggle(_ feed: String, raw: String?, titles: [String: String]) -> some View {
        AppSwitch(isOn: Binding(
            get: { keep[feed] ?? true },
            set: { keep[feed] = $0 }
        )) {
            Text(displayName(feed: feed, raw: raw, titles: titles)).lineLimit(2)
        }
    }

    /// The title of each subscribed show under its normalized feed; the
    /// first show of a feed wins, as the search over the list did.
    nonisolated static func titlesByFeed(_ shows: [PodcastShow]) -> [String: String] {
        var titles: [String: String] = [:]
        for show in shows {
            let feed = PodcastIdentity.normalizeFeedURL(show.feedURL)
            if titles[feed] == nil { titles[feed] = show.title }
        }
        return titles
    }

    /// Prefer a subscribed show's title (local feeds); else a compact URL.
    private func displayName(feed: String, raw: String?, titles: [String: String]) -> String {
        Self.shownName(feed: feed, raw: raw, title: titles[feed])
    }

    /// The name a feed of the conflict shows: the show's title, else the
    /// address in its shown form, which hides access in the query and the
    /// path; an open address stays as it is.
    nonisolated static func shownName(feed: String, raw: String?, title: String?) -> String {
        if let title, !title.isEmpty { return title }
        return PodcastIdentity.shownFeedAddress(raw ?? feed)
    }

    private func setAll(localKeep: Bool, serverKeep: Bool) {
        let sides = conflicts
        for f in sides.localOnly { keep[f] = localKeep }
        for f in sides.serverOnly { keep[f] = serverKeep }
    }

    private func load() async {
        loading = true
        // A failed load says its cause (offline, sign-in, server).
        let load = await GPodderSync.shared.conflictLoad()
        if case .ready(let loaded) = load {
            snapshot = loaded
        } else {
            snapshot = nil
            loadErrorText = GPodderSync.loadSentence(load)
        }
        loading = false
    }

    /// Apply on the state as it is now: the page may have stood open while
    /// this device or the server changed. What would leave this device is
    /// asked first, with its number; the rest is applied at once.
    private func apply() async {
        let sync = GPodderSync.shared
        applying = true
        applyErrorText = nil
        let load = await sync.conflictLoad()
        guard case .ready(let s) = load else {
            applyErrorText = GPodderSync.loadSentence(load)
            applying = false
            return
        }
        // The page shows the state it applies; a feed new in the conflict
        // keeps its default, kept.
        snapshot = s
        // Map the per-feed "keep" toggles to the pure resolution choices.
        var choices: [String: GPodderConflictResolution.Choice] = [:]
        let sides = GPodderConflictResolution.conflictingFeeds(local: s.localNorms, server: s.serverNorms)
        for feed in sides.localOnly {   // local-only: keep = keepLocal (push), else takeServer (drop)
            choices[feed] = (keep[feed] ?? true) ? .keepLocal : .takeServer
        }
        for feed in sides.serverOnly {  // server-only: keep = takeServer (subscribe), else keepLocal (drop)
            choices[feed] = (keep[feed] ?? true) ? .takeServer : .keepLocal
        }
        let actions = GPodderConflictResolution.resolve(
            local: s.localNorms, server: s.serverNorms, choices: choices)
        let removed = GPodderConflictResolution.removedHere(actions)
        guard removed == 0 else {
            asking = Asking(actions: actions, snapshot: s, removed: removed, sync: sync)
            applying = false
            return
        }
        await commit(actions, snapshot: s, sync: sync)
    }

    private func commit(_ actions: GPodderConflictResolution.Actions, snapshot s: GPodderSync.ConflictSnapshot,
                        sync: GPodderSync) async {
        applying = true
        applyErrorText = nil
        if let err = await sync.applyConflictResolution(actions, snapshot: s) {
            applyErrorText = err
            applying = false
        } else {
            applying = false
            dismiss()
        }
    }
}
