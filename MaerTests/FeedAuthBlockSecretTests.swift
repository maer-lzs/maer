// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The password of a private feed is held as `Secret` in the block Mär
/// Sync carries: describing, dumping or reflecting its credentials or an
/// entry shows no value. It comes out only into the sealed block and into
/// the keychain line „user\npassword“, and every way that writes the line
/// writes the plain password: an interpolated secret would write dots, and
/// a read back of the same dots would not notice.
@MainActor
@Suite(.serialized)
struct FeedAuthBlockSecretTests {
    private let password = "fa-pw-7"
    private var entry: FeedAuthBlock.Entry {
        FeedAuthBlock.Entry(credentials: FeedAuthBlock.Credentials(user: "hoerer", password: "fa-pw-7"), at: 1_000)
    }

    /// Every way a value is turned into text without asking for it.
    private func shown(_ subject: Any) -> [String] {
        var dumped = ""
        dump(subject, to: &dumped)
        let children = Mirror(reflecting: subject).children.map { String(describing: $0.value) }
        return [String(describing: subject), String(reflecting: subject), dumped] + children
    }

    @Test("credentials and an entry show the password neither described, nor dumped, nor reflected; the user still shows")
    func theBlockHidesThePassword() {
        for subject in [entry.credentials, entry] as [Any] {
            for text in shown(subject) { #expect(!text.contains(password), "the password shows: \(text)") }
        }
        #expect(shown(entry.credentials).joined().contains("hoerer"))
    }

    @Test("the resting line of an account carries the plain password")
    func theRestingLineIsPlain() {
        var written: [String] = []
        let landed = PodcastFeedAuth.rest(["feed-a": entry], for: "scope-\(UUID().uuidString.prefix(6))",
                                          saving: { _, value, _ in written.append(value); return true },
                                          loading: { _ in written.last })
        #expect(landed)
        #expect(written == ["hoerer\nfa-pw-7"], "the resting line: \(written)")
    }

    @Test("the live line written for a new owner carries the plain password")
    func theNewOwnersLineIsPlain() {
        var written: [String] = []
        let landed = PodcastFeedAuth.replaceForNewOwner(
            with: ["feed-b": entry], leaving: [], defaults: UserDefaults(suiteName: "FeedAuthBlockSecretTests-\(UUID().uuidString)")!,
            saving: { _, value, _ in written.append(value); return true },
            reading: { _ in written.last.map { .value(Secret($0)) } ?? .missing },
            deleting: { _ in })
        #expect(landed)
        #expect(written == ["hoerer\nfa-pw-7"], "the live line: \(written)")
    }

    @Test("applying a block lays the plain line into the keychain")
    func anAppliedBlockIsPlainInTheKeychain() {
        let feedKey = "feed-c-\(UUID().uuidString.prefix(8))"
        let suite = "FeedAuthBlockSecretTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer {
            KeychainStore.delete(forKey: "feedAuth.\(feedKey)")
            defaults.removePersistentDomain(forName: suite)
        }
        PodcastFeedAuth.apply([feedKey: entry], mine: [:], defaults: defaults)
        #expect(KeychainStore.load(forKey: "feedAuth.\(feedKey)")?.reveal() == "hoerer\nfa-pw-7")
    }

    @Test("a block goes there and back with the same password")
    func theBlockRoundTrips() throws {
        let data = try #require(FeedAuthBlock.encode(["feed-d": entry]))
        guard case .entries(let read) = FeedAuthBlock.decode(data) else {
            Issue.record("the block does not read back")
            return
        }
        #expect(read["feed-d"] == entry)
        #expect(String(decoding: data, as: UTF8.self).contains("fa-pw-7"), "the block carries the plain password before it is sealed")
    }
}
#endif
