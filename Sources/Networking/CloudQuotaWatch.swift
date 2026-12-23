// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import OSLog

/// The ONE place that asks WHY the key-value store changed.
///
/// The silent failure this project cannot afford: when the shared 1 MB is
/// exhausted, iCloud stops accepting writes and says so ONLY through this
/// reason code. No error at any call site. "Sync quietly stopped" then looks
/// exactly like "nothing changed", and two devices drift apart for weeks.
///
/// The check used to live inside the statistics sync, and that made its
/// coverage narrower than its purpose: that service bails out immediately when
/// the iCloud switch is off, while the three other cloud paths (podcast
/// progress, playlists, premium classification) observe the same notification
/// without ever looking at the reason. Exactly the case worth catching. The
/// channel fills up because `podcastProgress` fills it. Hung on a service
/// that has nothing to do with progress.
///
/// So the watch stands on its own and starts with the app, independent of any
/// single service and of every sync switch. A store nobody writes to still
/// reports a quota violation caused by someone else's writes.
@MainActor
final class CloudQuotaWatch {
    static let shared = CloudQuotaWatch()

    private let store: any UserChoiceCloudStore
    private var didStart = false
    /// Test-visible: the guard must register exactly once, however often the
    /// app's start path runs.
    private(set) var observerRegistrations = 0

    init(store: any UserChoiceCloudStore = CloudKeyValue.store) {
        self.store = store
    }

    func start() {
        guard !didStart else { return }
        didStart = true
        observerRegistrations += 1
        NotificationCenter.default.addObserver(
            self, selector: #selector(cloudChanged),
            name: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
            object: store as? NSUbiquitousKeyValueStore)
    }

    /// The reason of a change of the shared store, read once for every
    /// observer of its change notification.
    nonisolated static func reason(of note: Notification) -> Int? {
        note.userInfo?[NSUbiquitousKeyValueStoreChangeReasonKey] as? Int
    }

    /// Only the REASON crosses the actor boundary, not the notification: a
    /// `Notification` is not `Sendable`, and the code is all this needs.
    @objc private nonisolated func cloudChanged(_ note: Notification) {
        let reason = CloudQuotaWatch.reason(of: note)
        Task { @MainActor in Self.note(reason: reason) }
    }

    /// The rule itself. Pure enough to call from anywhere and to test without
    /// a store. Every observer of the change notification routes its reason
    /// through HERE; nobody re-implements the comparison.
    static func note(reason: Int?) {
        guard isQuotaViolation(reason) else { return }
        Logger.library.error("iCloud key-value quota exceeded — progress, playlists and stats stop syncing until space is freed")
        AppStorageKeys.noteCloudQuotaViolation()
        record(String(localized: "iCloud refused a write: the shared space is full"))
    }

    /// A pot refused BEFORE the write, because the carrier reckoned that it
    /// does not fit under the ceiling. The same stamp and the same history
    /// line as a refusal by the store, so the switch's line and the history
    /// stay the one surface; the numbers travel in the sentence.
    static func refuse(pot: String, _ reckoning: RoomLimit.Reckoning) {
        Logger.library.error("KVS pot=\(pot, privacy: .public) does not fit under the ceiling: \(reckoning.total) of \(reckoning.limit) bytes, nothing written")
        AppStorageKeys.noteCloudQuotaViolation()
        record(String(localized: "The data does not fit into iCloud's shared space (\(reckoning.total) of \(reckoning.limit) bytes), so nothing was written."))
    }

    /// A write CloudKit refused for good, in the same history: it stays in
    /// the carrier's queue, and nothing else would say why it does not go.
    static func refused(by failure: CloudStandFailure) {
        if let sentence = sentence(for: failure) { record(sentence) }
    }

    /// The sentence of a refusal, nil for a failure the next round heals.
    static func sentence(for failure: CloudStandFailure) -> String? {
        switch failure {
        case .full: String(localized: "iCloud refused a write: your iCloud storage is full")
        case .refused(let code, _): ErrorSentence.with(String(localized: "iCloud refused a write."), code: code)
        default: nil
        }
    }

    /// How long a refusal said once is not said again: every observer of the
    /// store hears the same refusal, and a round asks every few seconds.
    nonisolated static let silence: TimeInterval = 3600

    /// The user reads the sync history, not the log: a refused write is a
    /// failed run there, permanent like a tripped guard. Said once per
    /// `silence`, however many observers bring it.
    static func record(_ error: String, into history: any SyncHistoryStoring = SyncHistoryStore.shared, now: Date = Date()) {
        let said = history.entries.contains {
            $0.service == .iCloud && $0.error == error && abs(now.timeIntervalSince($0.startedAt)) < silence
        }
        guard !said else { return }
        history.append(SyncHistory.entry(
            service: .iCloud, direction: .up, counters: [], duration: 0,
            error: error, deviceId: SyncHistoryStore.entryDeviceId, startedAt: now))
    }

    /// Whether a reason code means "the channel is full". Named so a caller
    /// reads as a question, and so the test does not have to name Apple's
    /// constant twice.
    nonisolated static func isQuotaViolation(_ reason: Int?) -> Bool {
        reason == NSUbiquitousKeyValueStoreQuotaViolationChange
    }
}
