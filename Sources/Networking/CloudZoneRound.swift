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
    /// The name under which the account of the image and the queue is kept.
    private var ownerName: String { markName + "Owner" }
    /// The carrier's name in the log lines (`PLAYLIST`, `STAND`).
    private let family: String
    /// What carries on without the account, in the log line.
    private let fallbackName: String

    private(set) var token: Data?
    /// The token the carrier's rows belong to as it last handed them over;
    /// it goes to the defaults once those rows landed (`keepToken`).
    private var noted: Data?
    /// Whether the zone was made, and under which count of account changes.
    private var made = false
    private var madeUnder = 0
    /// The zone is there, for the account signed in now.
    var zoneReady: Bool { made && madeUnder == accounts.changes }
    private let accounts: CloudAccountWatch
    /// What waits to be sent was not compared with the cloud: since the
    /// start, or since a send failed.
    private var waitsUnasked = true
    private var subscribed: Bool
    private var running = false
    private(set) var stopped = false
    /// The account said no this session: the key-value carrier runs.
    private(set) var fellBack = false
    /// Runs when the account says no, after the round has fallen back.
    var onNoAccount: (@MainActor () -> Void)?
    /// Runs when another account is signed in than the one the image and
    /// the queue belong to: the carrier empties both and starts anew.
    var onOtherAccount: (@MainActor () -> Void)?
    /// Whether the carrier's rows are written as it holds them.
    var rowsLanded: (@MainActor () async -> Bool)?
    /// Hears every failure of a send the cloud named; whoever hears says
    /// the refusals. A pull that fails refuses no write.
    private let onRefusal: @MainActor (CloudStandFailure) -> Void

    init(database: any CloudZoneDatabase<Record>, defaults: UserDefaults,
         tokenKey: String, subscribedKey: String, family: String, fallbackName: String,
         accounts: CloudAccountWatch? = nil,
         onRefusal: @escaping @MainActor (CloudStandFailure) -> Void = { CloudQuotaWatch.refused(by: $0) }) {
        self.database = database
        self.accounts = accounts ?? .shared
        self.onRefusal = onRefusal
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
        noted = nil
        defaults.removeObject(forKey: markName)
    }

    /// The carrier handed its image and its queue to its rows: the token
    /// belongs to them.
    func noteToken() { noted = token }

    /// The token into the defaults, once the rows it belongs to landed. The
    /// rows are written later than they are handed over; kept before them,
    /// the token would skip every record a run ended in between had not
    /// written yet.
    private func keepToken() async {
        guard !stopped, let mark = noted, defaults.data(forKey: markName) != mark else { return }
        guard await rowsLanded?() ?? true else { return }
        // The carrier can stop, or its zone go, while the rows are written.
        guard !stopped, noted != nil else { return }
        defaults.set(mark, forKey: markName)
    }

    /// Whether what waits may go out: a record is saved over whatever the
    /// cloud holds, so one that waited is compared first. `pull` brings the
    /// changes and drops from the queue what the cloud holds newer.
    /// Unanswered, everything goes on waiting.
    func compared(waits: Bool, pull: () async -> Bool) async -> Bool {
        guard waitsUnasked, waits else { return true }
        guard await pull() else { return false }
        waitsUnasked = false
        return true
    }

    /// A whole pull ran and nothing waits: whatever is written from here on
    /// is new.
    func nothingWaits() { waitsUnasked = false }

    /// A send that failed: what it carried waits from now on.
    func noteUnsent(_ error: Error, by caller: String, waiting: String) {
        waitsUnasked = true
        if let failure = error as? CloudStandFailure { onRefusal(failure) }
        note(error, by: caller, waiting: waiting)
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
        let changes = accounts.changes
        switch await database.account() {
        case .none:
            fallBack(by: caller)
            return
        case .unsure:
            Logger.library.notice("\(self.family, privacy: .public) cloud account unsure by=\(caller, privacy: .public); the next round asks again")
            return
        case .available(let owner):
            guard !stopped else { return }
            follow(owner, by: caller)
        }
        if !zoneReady {
            do {
                try await database.ensureZone()
                made = true
                madeUnder = changes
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
        await keepToken()
    }

    /// The account the image and the queue belong to. Under another one the
    /// zone, the token and the push are not this account's, and what waits
    /// was meant for the one before: everything starts anew. A device that
    /// noted no account yet notes this one.
    private func follow(_ owner: String, by caller: String) {
        let before = defaults.string(forKey: ownerName)
        guard before != owner else { return }
        if before != nil {
            Logger.library.notice("\(self.family, privacy: .public) cloud account changed by=\(caller, privacy: .public); image and queue start anew")
            made = false
            forgetToken()
            subscribed = false
            defaults.removeObject(forKey: pushName)
            waitsUnasked = true
            onOtherAccount?()
        }
        defaults.set(owner, forKey: ownerName)
    }

    /// How a pull ended: every page taken (and whether it ran from the
    /// start, which names no deletions), or cut by a failure or a stop.
    enum PullEnd: Equatable { case whole(fromStart: Bool), cut }

    /// The pages since the token. `restart` runs when an expired token
    /// sends the pull back to the start, so the carrier drops what it
    /// collected for a new image; `take` lays one page into the image.
    /// A pull from the start is whole or none: its token stands only after
    /// the last page, so one that broke off begins again and the image is
    /// built from every record.
    func pull(by caller: String, waiting: @autoclosure () -> String,
              restart: () -> Void, take: (CloudZoneChanges<Record>) -> Void) async -> PullEnd {
        var fromStart = token == nil
        var at = token
        var more = true
        while more {
            let page: CloudZoneChanges<Record>
            do {
                page = try await database.changes(since: at)
            } catch let failure as CloudStandFailure where failure == .tokenExpired {
                forgetToken()
                at = nil
                fromStart = true
                restart()
                Logger.library.notice("\(self.family, privacy: .public) cloud token expired, fetching from the start by=\(caller, privacy: .public)")
                continue
            } catch {
                note(error, by: caller, waiting: waiting())
                return .cut
            }
            // A carrier stopped while the page was asked takes no page,
            // asks no further one and stores no token. Nor does one whose
            // account changed meanwhile: the page may be either account's.
            guard !stopped, zoneReady else { return .cut }
            take(page)
            at = page.token
            if !fromStart { token = at }
            more = page.moreComing
        }
        token = at
        return .whole(fromStart: fromStart)
    }

    /// A failure of the zone, the account or the transport. `waiting` is
    /// what the carrier still has to send, for the log line.
    func note(_ error: Error, by caller: String, waiting: String) {
        // The person deleted the app's iCloud data: the zone, its changes and
        // its subscription went with it. The next pass makes the zone again,
        // asks from the start and sends what waits.
        if let failure = error as? CloudStandFailure, failure == .zoneGone {
            noted = nil
            CloudZoneForgetting.forget(zoneReady: &made, token: &token, subscribed: &subscribed,
                                       defaults: defaults, tokenKey: markName, subscribedKey: pushName,
                                       family: family, by: caller)
            return
        }
        if let failure = error as? CloudStandFailure, failure == .noAccount {
            fallBack(by: caller)
            return
        }
        if let failure = error as? CloudStandFailure, failure == .closed {
            Logger.library.notice("\(self.family, privacy: .public) iCloud is off in the app by=\(caller, privacy: .public); \(waiting, privacy: .public)")
            return
        }
        Logger.library.error("\(self.family, privacy: .public) cloud failed reason=\(String(describing: error), privacy: .public) by=\(caller, privacy: .public); \(waiting, privacy: .public)")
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
