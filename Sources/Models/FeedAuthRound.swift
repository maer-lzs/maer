// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// What one round of carrying the feed credentials decides, as a pure
/// function.
///
/// The runner around it opens envelopes and talks to the keychain and the
/// service; it decides nothing. Every choice that could lose a credential
/// lives here, where a test can reach it without a device, without a
/// network and without a key.
nonisolated enum FeedAuthRound {
    struct Plan: Equatable {
        /// What this device should hold afterwards. Nil when it already
        /// holds exactly that, so a round that changes nothing writes
        /// nothing.
        let apply: [String: FeedAuthBlock.Entry]?
        /// What this device should put up as its own block. Nil exactly
        /// when `hold` names a reason.
        let putUp: [String: FeedAuthBlock.Entry]?
        /// What the page says.
        let block: FeedAuthStanding.Block
        /// Why nothing goes up, or nil when it does.
        let hold: Hold?
    }

    /// The reasons to hold the own block back, each with the words the log
    /// line uses. One line said "the code is not this account's" for a
    /// newer format too, which is a different fact with a different remedy.
    enum Hold: Equatable {
        /// The other devices' blocks were not listed yet in this session. An
        /// empty store before the first listing is not an empty account:
        /// measured, a device wrote its block 4 ms after signing in, before
        /// it had seen a single foreign one.
        case notListedYet
        /// Blocks exist and none opens with this device's code.
        case sealedForAnother
        /// A newer build wrote a format this one cannot read.
        case newerFormat(Int)

        var logReason: String {
            switch self {
            case .notListedYet: return "the other devices' blocks are not listed yet"
            case .sealedForAnother: return "the code is not this account's"
            case .newerFormat(let version): return "a newer build wrote format \(version)"
            }
        }
    }

    /// - Parameters:
    ///   - mine: what this device holds, with moments.
    ///   - theirs: the other devices' blocks, already opened and decoded.
    ///     One element per block this device could read.
    ///   - openings: what came out of EVERY other device's block, including
    ///     the ones that did not open. This is what decides whether this
    ///     device's code belongs here, so it must carry the failures too;
    ///     passing only the successes would make a wrong code look like an
    ///     empty account.
    ///   - removed: the sign-ins the person removed on this device, with the
    ///     moment. A removal does not travel, but it holds here: what the
    ///     others wrote before it neither comes back nor goes up from here;
    ///     a sign-in entered after it arrives like any other.
    ///   - listed: whether the other devices' blocks were listed at least
    ///     once in this session. Before that, `theirs` and `openings` say
    ///     nothing, and nothing goes up.
    static func plan(mine: [String: FeedAuthBlock.Entry],
                     theirs: [[String: FeedAuthBlock.Entry]],
                     openings: [FeedAuthBlock.Opening],
                     removed: [String: Double] = [:],
                     listed: Bool) -> Plan {
        let block = FeedAuthStanding.block(fromForeign: openings)
        var incoming: [String: FeedAuthBlock.Entry] = [:]
        for side in theirs {
            let standing = side.filter { feedKey, entry in removed[feedKey].map { entry.at > $0 } ?? true }
            incoming = FeedAuthMerge.union(local: incoming, remote: standing)
        }
        let merged = FeedAuthMerge.union(local: mine, remote: incoming)
        let apply = FeedAuthMerge.differs(merged, from: mine) ? merged : nil
        // Holding back is about the OWN block only. Whatever arrived and
        // could be read is still worth keeping: a credential that opened is
        // one this account owns, whatever the rest of the far side looks
        // like.
        //
        // **What goes up is the UNION, not this device's own stock, and the
        // reason is retirement.** A phone that is sold, lost or wiped takes
        // its document with it; if each device only ever published what it
        // personally held, the credentials that lived on that one device
        // would go with it even though another device had already read
        // them. Publishing the union means every device that ever saw a
        // credential keeps it alive for the others.
        //
        // **The price, measured and not estimated:** the union lies on the
        // service once PER DEVICE. A key is at most 16 characters (an FNV
        // hash of the normalised feed address), so one feed costs about 106
        // bytes and 25 feeds seal to about 3.7 kB. Ten devices carrying that
        // union is 36 kB, which is 0.05 percent of the service's 64 MiB body
        // limit. A witness holds the number so it cannot drift silently.
        //
        // The same union on the 1 MB key-value store would be a budget
        // question, and that is exactly the channel this class is leaving.
        let hold = listed ? hold(for: block) : .notListedYet
        return Plan(apply: apply, putUp: hold == nil ? merged : nil, block: block, hold: hold)
    }

    /// The hold a far side asks for, following `FeedAuthStanding.mayWrite`.
    static func hold(for block: FeedAuthStanding.Block) -> Hold? {
        guard !FeedAuthStanding.mayWrite(block) else { return nil }
        switch block {
        case .newerFormat(let version): return .newerFormat(version)
        case .none, .opens, .sealedForAnother: return .sealedForAnother
        }
    }

    /// Whether what a round applies brings access this device did not hold:
    /// a feed it had no sign-in for, or a feed whose sign-in changed on
    /// another device. Either earns the waiting feeds their one fresh
    /// attempt; a changed password is as much an arrival as a new one.
    static func accessArrived(apply: [String: FeedAuthBlock.Entry],
                              mine: [String: FeedAuthBlock.Entry]) -> Bool {
        apply.contains { mine[$0.key]?.credentials != $0.value.credentials }
    }

    // MARK: - The feed key
    /// Whether another device's block counts toward "does this device's key
    /// belong here". A device with the feed key writes only feed-sealed
    /// blocks, which every device of the account opens, so a CODE-sealed
    /// block it cannot open splits nothing: that device re-seals its own
    /// block with the feed key once it has one. A feed-sealed block that
    /// does not open still counts, because that is a different password.
    /// Without the feed key everything counts, as before.
    static func counts(envelope: Int?, opening: FeedAuthBlock.Opening, hasFeed: Bool) -> Bool {
        guard hasFeed, envelope == codeEnvelope else { return true }
        if case .plaintext = opening { return true }
        return false
    }

    /// The envelope a round writes: the feed key's when this device has
    /// one, never the code's then; without it, the code's as before.
    static func writes(hasFeed: Bool) -> Int { hasFeed ? feedEnvelope : codeEnvelope }

    /// Whether a round puts its block up at all: only when its content or
    /// its envelope differs from what already stands for this device, read
    /// OPENED. Sealing takes a fresh salt and nonce every time, so the bytes
    /// of two seals of the same content never match; comparing bytes wrote
    /// on every round. Measured on build 42: two devices answered each
    /// other's new version with one of their own, about nine writes a
    /// second each, all of them `entries=0`.
    static func mustPutUp(_ putUp: [String: FeedAuthBlock.Entry], envelope: Int,
                          standing: [String: FeedAuthBlock.Entry]?, standingEnvelope: Int?) -> Bool {
        standing != putUp || standingEnvelope != envelope
    }

    /// The device code may go once this device's own block sealed with the
    /// feed key stands at the service: from then on nothing this device
    /// needs is sealed with the code. A device without the feed key keeps
    /// its code.
    static func mayForgetCode(hasFeed: Bool, hasCode: Bool, ownFeedBlockStands: Bool) -> Bool {
        hasFeed && hasCode && ownFeedBlockStands
    }

    /// The envelope numbers, here so the pure side can speak of them
    /// (`FeedAuthCrypto` seals with the same numbers).
    static let codeEnvelope = 1
    static let feedEnvelope = 2
}
