// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import SwiftUI

/// The persisted sync history (last 50 runs). A plain list. Guard events
/// (mass-delete veto) are permanently marked entries, not transient warnings.
struct SyncHistoryView: View {
    @ObservedObject private var store = SyncHistoryStore.shared

    /// The "last checked" header: every service whose clean run leaves a
    /// stamp, in the order the service says (`checkedOrder`).
    private var checkedRows: [(service: SyncHistoryEntry.Service, date: Date)] {
        SyncHistoryEntry.Service.checkedOrder.compactMap { service in
            store.lastChecked[service.rawValue].map { (service, $0) }
        }
    }

    var body: some View {
        List {
            // Per-service "last checked". A check that changed nothing
            // (clean ABS flush, live music refresh, no-op gpodder/iCloud) leaves
            // no ring entry but still updates its stamp here.
            if !checkedRows.isEmpty {
                Section {
                    ForEach(checkedRows, id: \.service) { row in
                        HStack {
                            Label(serviceLabel(row.service), systemImage: serviceIcon(row.service))
                                .font(.subheadline)
                            Spacer()
                            Text(row.date.formatted(.relative(presentation: .named)))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                } header: {
                    Text("Last checked")
                }
            }

            Section {
                if store.entries.isEmpty {
                    EmptyStateView(
                        "No sync runs yet",
                        systemImage: "arrow.triangle.2.circlepath",
                        description: Text("Sync runs appear here as they happen.")
                    )
                } else {
                    ForEach(store.entries) { entry in
                        row(entry)
                    }
                }
            } header: {
                if !store.entries.isEmpty { Text("Recent changes") }
            }
        }
        .navigationTitle("Sync History")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// The guard note of an entry: a tripped guard or a rescue, with its shield.
    static func guardNoteLine(_ note: String) -> some View {
        Label(note, systemImage: "shield.lefthalf.filled")
            .font(.caption)
            .foregroundStyle(HintTone.color)
    }

    private func row(_ entry: SyncHistoryEntry) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                // The source a run reached where the service alone does not
                // say it (the progress queue serves several servers).
                Label(SyncHistory.heading(of: entry, service: serviceLabel(entry.service)), systemImage: serviceIcon(entry.service))
                    .font(.subheadline.weight(.medium))
                Spacer()
                Text(entry.startedAt.formatted(.relative(presentation: .named)))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if !entry.counters.isEmpty {
                Text(Self.summary(entry.counters))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if entry.duration >= 0.5 {
                Text(Duration.seconds(entry.duration)
                    .formatted(.units(allowed: [.minutes, .seconds], width: .narrow)))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            if let guardNote = entry.guardNote {
                Self.guardNoteLine(guardNote)
            }
            // Possible data loss: name exactly which feeds a sync removed, so a
            // suspected subscription loss is inspectable after the fact.
            if let removed = entry.removedFeeds, !removed.isEmpty {
                VStack(alignment: .leading, spacing: 1) {
                    ForEach(removed, id: \.self) { feed in
                        // Defense in depth: a line reads masked already
                        // (`SyncHistoryEntry.init(from:)`); the page asks the rule once more.
                        Label(SyncHistory.redactedFeedLine(feed), systemImage: "minus.circle")
                            .font(.caption2)
                            .foregroundStyle(.red)
                    }
                }
            }
            if let error = entry.error {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
        .padding(.vertical, 2)
    }

    private func serviceLabel(_ service: SyncHistoryEntry.Service) -> String {
        switch service {
        case .gpodder: return "gpodder"
        case .absProgress: return "Audiobookshelf"
        case .iCloud: return "iCloud"
        case .music: return String(localized: "Music")
        case .maerSync: return "Mär Sync"
        case .statistics: return String(localized: "Statistics")
        }
    }

    private func serviceIcon(_ service: SyncHistoryEntry.Service) -> String {
        switch service {
        case .gpodder: return "antenna.radiowaves.left.and.right"
        case .absProgress: return "externaldrive.connected.to.line.below"
        case .iCloud: return "icloud"
        case .music: return "music.note"
        case .maerSync: return "arrow.triangle.2.circlepath"
        case .statistics: return "chart.bar"
        }
    }

    /// "2 subscriptions sent, 1,299 positions received". Counters in
    /// display order; sent and received, never up and down, which read as
    /// moving a row in a list.
    static func summary(_ counters: [SyncHistoryEntry.Counter]) -> String {
        counters.map { counter in
            switch counter.key {
            case .subscriptionsUp:
                return String(localized: "\(counter.value) subscriptions sent")
            case .subscriptionsDown:
                return String(localized: "\(counter.value) subscriptions received")
            case .positionsUp:
                return String(localized: "\(counter.value) positions sent")
            case .positionsDown:
                return String(localized: "\(counter.value) positions received")
            case .albumsUpdated:
                return String(localized: "\(counter.value) albums updated")
            case .songsUpdated:
                return String(localized: "\(counter.value) songs updated")
            case .subscriptionsRemovedLocally:
                return String(localized: "\(counter.value) subscriptions removed locally")
            case .subscriptionsRemovedFromServer:
                return String(localized: "\(counter.value) subscriptions removed on server")
            case .subscriptionsNeedingSignIn:
                return String(localized: "\(counter.value) feeds need a sign-in")
            case .subscriptionsNotFollowed:
                return String(localized: "\(counter.value) feeds could not be followed")
            }
        }.joined(separator: ", ")
    }
}
