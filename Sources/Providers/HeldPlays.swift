// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import OSLog

/// The plays that wait for their music server, on the disk: one row per
/// play. A play that did not go through is booked all the same, so the next
/// progress call does not count it again, and it goes out at the passes of
/// the queue. Where nobody can tell whether a play counted, it is given up
/// rather than counted twice.
@MainActor
final class HeldPlays {
    /// The app's one list.
    static let app = HeldPlays(database: .shared)

    private let keeper: RowKeeper<HeldPlay>?
    private var plays: [String: HeldPlay] = [:]
    /// The accounts whose plays are on their way.
    private var passes: Set<String> = []
    /// Counts the sign-ins that were deleted, so a play still on its way
    /// then is not kept for an account that left.
    private var forgets = 0

    /// `database` nil keeps the plays in memory only.
    init(database: MaerDatabase?) {
        keeper = database.map { RowKeeper(database: $0, table: .heldPlay, label: "HELDPLAY") }
        guard let keeper else { return }
        plays = keeper.startNow() ?? [:]
        keeper.adopt = { [weak self] rows in
            guard let self else { return }
            self.plays = RowKeeper.union(read: rows, run: self.plays)
        }
    }

    /// The plays of an account, the oldest first.
    func waiting(for account: String) -> [HeldPlay] { entries(for: account).map(\.play) }

    private func entries(for account: String) -> [(id: String, play: HeldPlay)] {
        plays.filter { $0.value.account == account }.sorted { $0.value.heardMs < $1.value.heardMs }
            .map { (id: $0.key, play: $0.value) }
    }

    /// Keeps a play. An account holds `HeldPlayRule.limit` of them, the
    /// oldest go first.
    func hold(_ play: HeldPlay) {
        plays[UUID().uuidString] = play
        let over = entries(for: play.account).dropLast(HeldPlayRule.limit)
        if !over.isEmpty {
            for entry in over { plays[entry.id] = nil }
            Logger.music.notice("HELDPLAY over the limit of \(HeldPlayRule.limit): \(over.count) of the oldest dropped")
        }
        save()
    }

    /// Sends a play heard now. One that did not go through is kept and
    /// counts as booked; one the server will never take is the caller's.
    func count(_ song: String, for account: String, heard: Date, by send: (String) async throws -> Void) async throws {
        let before = forgets
        do {
            try await send(song)
        } catch {
            let fate = HeldPlayRule.fate(of: error)
            guard fate != .gone else { throw error }
            guard before == forgets else { return }
            hold(HeldPlay(song: song, account: account, heardMs: heard.timeIntervalSince1970 * 1000, isUnderway: fate == .underway))
            Logger.music.notice("HELDPLAY kept song=\(song, privacy: .private(mask: .hash)) underway=\(fate == .underway) reason=\(FailureReason.of(error), privacy: .public)")
        }
    }

    /// One pass over the plays of an account, one after the other. `last`
    /// asks the server when the song was played last: for a play that may
    /// have arrived, and for every one where `asksAlways`. Each play is
    /// noted as underway on the disk before it leaves. `lacks` asks whether a
    /// failure that says nothing by itself is the server's own word that it
    /// does not have the song.
    func send(for account: String, slackMs: Double, asksAlways: Bool = true, last: (String) async throws -> LastPlay,
              lacks: (any Error) async -> Bool = { _ in false }, _ send: (String, Double) async throws -> Void) async {
        guard keeper?.readAgainNow() ?? true, passes.insert(account).inserted else { return }
        defer { passes.remove(account) }
        var refused: (answer: String, times: Int)?
        for (id, play) in entries(for: account) where plays[id] != nil {
            do {
                let known = play.isUnderway || asksAlways ? try await last(play.song) : .unnamed
                // The sign-in may have been deleted while the server answered.
                guard plays[id] != nil else { continue }
                if play.isUnderway, HeldPlayRule.arrived(heardMs: play.heardMs, last: known, slackMs: slackMs) {
                    Logger.music.notice("HELDPLAY taken as arrived song=\(play.song, privacy: .private(mask: .hash))")
                    drop(id)
                    continue
                }
                note(id, underway: true)
                await keeper?.awaitPendingWrites()
                guard plays[id] != nil else { continue }
                do {
                    try await send(play.song, HeldPlayRule.sentMs(heardMs: play.heardMs, last: known))
                    drop(id)
                    refused = nil
                } catch {
                    if HeldPlayRule.fate(of: error) == .waits { note(id, underway: false) }
                    throw error
                }
            } catch {
                var isGone = HeldPlayRule.fate(of: error) == .gone
                if !isGone { isGone = await lacks(error) }
                if isGone { drop(id) }
                let isKept = plays[id] != nil
                Logger.music.notice("HELDPLAY not sent song=\(play.song, privacy: .private(mask: .hash)) kept=\(isKept) reason=\(FailureReason.of(error), privacy: .public)")
                guard !isGone, HeldPlayRule.endsPass(error) else { continue }
                // A refusal may be about this one song: the next one is
                // asked, until the server has said the same too often.
                guard let answer = HeldPlayRule.refusal(error) else { return }
                refused = (answer, refused?.answer == answer ? (refused?.times ?? 0) + 1 : 1)
                if refused?.times == HeldPlayRule.equalRefusals { return }
            }
        }
    }

    /// The plays of the accounts that go on as `account` are its own.
    func follow(to account: String, where isBefore: (String) -> Bool) {
        let theirs = plays.filter { $0.value.account != account && isBefore($0.value.account) }
        guard !theirs.isEmpty else { return }
        for (id, play) in theirs {
            plays[id] = HeldPlay(song: play.song, account: account, heardMs: play.heardMs, isUnderway: play.isUnderway)
        }
        save()
    }

    /// The sign-in at a service was deleted: its plays go with it.
    func forget(service: String) {
        forgets += 1
        let kept = plays.filter { !$0.value.account.hasPrefix(service + "|") }
        guard kept.count < plays.count else { return }
        Logger.music.notice("HELDPLAY the sign-in left: \(self.plays.count - kept.count) plays dropped")
        plays = kept
        save()
    }

    private func note(_ id: String, underway: Bool) {
        guard plays[id] != nil, plays[id]?.isUnderway != underway else { return }
        plays[id]?.isUnderway = underway
        save()
    }

    private func drop(_ id: String) {
        guard plays.removeValue(forKey: id) != nil else { return }
        save()
    }

    private func save() {
        keeper?.write(emptying: .allowed) { [weak self] in self?.plays ?? [:] }
    }

    /// Waits for every queued write of the rows.
    func awaitPendingWrites() async { await keeper?.awaitPendingWrites() }
}

extension HeldPlayRule {
    /// What a failed send leaves of a play: the errors of both music clients.
    nonisolated static func fate(of failure: any Error) -> Fate {
        if failure is any EndedUnasked || failure is CleartextRefusal { return .waits }
        switch failure as? JellyfinClient.JellyfinError {
        case .http(let status): return fate(ofStatus: status)
        case .network, .unreached, .decoding: return .underway
        case .badURL, .neverSent, .auth, .blockedHere, .redirected, .signInAgain, .accessUnknown: return .waits
        case nil: break
        }
        switch failure as? SubsonicClient.SubsonicError {
        case .http(let status): return fate(ofStatus: status)
        // The song is not there, or a part of the request is missing.
        case .api(let code, _): return code == 70 || code == 10 ? .gone : .waits
        case .network, .unreached, .decoding: return .underway
        case .badURL, .neverSent, .blockedHere, .redirected, .keySignInNeedsEncryption, .keySignInOffered: return .waits
        case nil: return .underway
        }
    }

    /// The answer of a server that refuses what was asked, by its code; nil
    /// for a failure of the way, of the server itself or of the sign-in,
    /// which every other song would meet too.
    nonisolated static func refusal(_ failure: any Error) -> String? {
        func ofStatus(_ status: Int) -> String? {
            if StatusMeaning.isServerFailure(status: status) { return nil }
            switch StatusMeaning.from(status: status) {
            case .signIn, .throttled: return nil
            case .notFound, .server: return "http \(status)"
            }
        }
        if case .http(let status)? = failure as? JellyfinClient.JellyfinError { return ofStatus(status) }
        switch failure as? SubsonicClient.SubsonicError {
        case .http(let status): return ofStatus(status)
        // 20 and 30 are the versions, 40 to 50 the sign-in, 60 the licence.
        case .api(let code, _): return (20...60).contains(code) ? nil : "api \(code)"
        default: return nil
        }
    }

    /// Whether the plays behind may meet the same failure: one about the
    /// server, the way to it or the sign-in, not about this song.
    nonisolated static func endsPass(_ failure: any Error) -> Bool {
        guard fate(of: failure) != .gone else { return false }
        if case .http(500)? = failure as? JellyfinClient.JellyfinError { return false }
        switch failure as? SubsonicClient.SubsonicError {
        case .http(500), .api(code: 0, _): return false
        default: return true
        }
    }
}
