// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import OSLog

/// The round every CloudKit carrier runs against its zone: the account,
/// the zone, the silent push once, then the carrier's own steps, and the
/// loop over the pages of the changes since the token. The carrier owns
/// it and keeps its image, its queue and its rules; the round keeps what
/// is the zone's: the token, whether the zone and the push are there,
/// whether the account said no, and the stop.
///
/// A stop can land at every wait: the round asks for it after each, and
/// after every page.
@MainActor
final class CloudZoneRound<Record: Equatable & Sendable> {
    let database: any CloudZoneDatabase<Record>
    private let defaults: UserDefaults
    /// The names under which the token and the push mark are kept.
    private let markName: String
    private let pushName: String
    /// The carrier's name in the log lines (`PLAYLIST`, `STAND`).
    private let family: String
    /// What carries on without the account, in the log line.
    private let fallbackName: String

    private(set) var token: Data?
    func noteToken() {}
    private(set) var zoneReady = false
    private var subscribed: Bool
    private var running = false
    private(set) var stopped = false
    /// The account said no this session: the key-value carrier runs.
    private(set) var fellBack = false
    /// Runs when the account says no, after the round has fallen back.
    var onNoAccount: (@MainActor () -> Void)?

    init(database: any CloudZoneDatabase<Record>, defaults: UserDefaults,
         tokenKey: String, subscribedKey: String, family: String, fallbackName: String,
         accounts: CloudAccountWatch? = nil,
         onRefusal: @escaping @MainActor (CloudStandFailure) -> Void = { _ in }) {
        self.database = database
        self.defaults = defaults
        markName = tokenKey
        pushName = subscribedKey
        self.family = family
        self.fallbackName = fallbackName
        token = defaults.data(forKey: tokenKey)
        subscribed = defaults.bool(forKey: subscribedKey)
    }

    /// The next pull starts from the beginning.
    func forgetToken() {
        token = nil
        defaults.removeObject(forKey: markName)
    }

    func saveToken() {
        if let token { defaults.set(token, forKey: markName) }
    }

    func stop() { stopped = true }

    /// One round: account, zone, the silent push once, then the carrier's
    /// steps in order. The push is an accelerator: a failure to ask for it
    /// costs speed, never correctness, the poll carries on.
    func run(by caller: String, waiting: @autoclosure () -> String,
             steps: [@MainActor () async -> Void]) async {
        guard !stopped, !fellBack, !running else { return }
        running = true
        defer { running = false }
        guard case .available = await database.account() else {
            fallBack(by: caller)
            return
        }
        guard !stopped else { return }
        if !zoneReady {
            do {
                try await database.ensureZone()
                zoneReady = true
            } catch {
                note(error, by: caller, waiting: waiting())
                return
            }
        }
        guard !stopped else { return }
        if !subscribed {
            do {
                try await database.ensureSubscription()
                subscribed = true
                defaults.set(true, forKey: pushName)
                Logger.library.notice("\(self.family, privacy: .public) cloud push subscribed by=\(caller, privacy: .public)")
            } catch {
                Logger.library.notice("\(self.family, privacy: .public) cloud push subscribe failed reason=\(String(describing: error), privacy: .public); the poll carries on")
            }
        }
        for step in steps {
            guard !stopped else { return }
            await step()
        }
    }

    /// How a pull ended: every page taken (and whether it ran from the
    /// start, which names no deletions), or cut by a failure or a stop.
    enum PullEnd: Equatable { case whole(fromStart: Bool), cut }

    /// The pages since the token. `restart` runs when an expired token
    /// sends the pull back to the start, so the carrier drops what it
    /// collected for a new image; `take` lays one page into the image.
    func pull(by caller: String, waiting: @autoclosure () -> String,
              restart: () -> Void, take: (CloudZoneChanges<Record>) -> Void) async -> PullEnd {
        var fromStart = token == nil
        var more = true
        while more {
            let page: CloudZoneChanges<Record>
            do {
                page = try await database.changes(since: token)
            } catch let failure as CloudStandFailure where failure == .tokenExpired {
                forgetToken()
                fromStart = true
                restart()
                Logger.library.notice("\(self.family, privacy: .public) cloud token expired, fetching from the start by=\(caller, privacy: .public)")
                continue
            } catch {
                note(error, by: caller, waiting: waiting())
                return .cut
            }
            // A carrier stopped while the page was asked takes no page,
            // asks no further one and stores no token.
            guard !stopped else { return .cut }
            take(page)
            token = page.token
            more = page.moreComing
        }
        return .whole(fromStart: fromStart)
    }

    /// A failure of the zone, the account or the transport. `waiting` is
    /// what the carrier still has to send, for the log line.
    func note(_ error: Error, by caller: String, waiting: String) {
        // The person deleted the app's iCloud data: the zone, its changes and
        // its subscription went with it. The next pass makes the zone again,
        // asks from the start and sends what waits.
        if let failure = error as? CloudStandFailure, failure == .zoneGone {
            CloudZoneForgetting.forget(zoneReady: &zoneReady, token: &token, subscribed: &subscribed,
                                       defaults: defaults, tokenKey: markName, subscribedKey: pushName,
                                       family: family, by: caller)
            return
        }
        if let failure = error as? CloudStandFailure, failure == .noAccount {
            fallBack(by: caller)
            return
        }
        Logger.library.error("\(self.family, privacy: .public) cloud failed reason=\(String(describing: error), privacy: .public) by=\(caller, privacy: .public); \(waiting, privacy: .public)")
    }

    func noteUnsent(_ error: Error, by caller: String, waiting: String) {
        note(error, by: caller, waiting: waiting)
    }

    private func fallBack(by caller: String) {
        fellBack = true
        Logger.library.notice("\(self.family, privacy: .public) cloud unavailable reason=noAccount by=\(caller, privacy: .public); the key-value \(self.fallbackName, privacy: .public) carries on")
        onNoAccount?()
    }
}

/// The image of a cloud carrier, one rule for every carrier. After a pull
/// from the start it is what the pull brought, with the values this device
/// still has to send laid over it. A queued removal keeps the record the
/// cloud holds: the image is what an arriving record is compared with
/// (`CloudZoneRemoval`), and only what is shown hides the removal. Such a
/// pull names no deletions, so a record deleted meanwhile is simply not in
/// it and leaves the image.
nonisolated enum CloudZoneImage {
    static func rebuilt<Value>(whole: [String: Value], queued: [String: Value]) -> [String: Value] {
        var out = whole
        for (key, value) in queued { out[key] = value }
        return out
    }

    /// What the runner is shown: the image without the queued removals.
    static func shown<Value>(image: [String: Value], removed: Set<String>) -> [String: Value] {
        removed.isEmpty ? image : image.filter { !removed.contains($0.key) }
    }
}

/// A queued removal against a record that arrives from the cloud.
nonisolated enum CloudZoneRemoval {
    /// The removal stands only against the record the image held: that one
    /// was listed again (a pull from the start lists every record). A record
    /// that differs was written anew by another device, and it wins.
    static func stands<Value: Equatable>(held: Value?, arriving: Value) -> Bool {
        held == arriving
    }
}
