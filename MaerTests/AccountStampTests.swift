// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// Whose something is that waits or runs, asked right before it is written.
@MainActor
@Suite(.serialized, .ownStores)
struct AccountStampTests {
    private let server = "https://abs.example"

    private func signIn(at server: String, user: String?, name: String? = nil) {
        AppStorageKeys.set(server, for: AppStorageKeys.absSignedInServer)
        AppStorageKeys.set(user, for: AppStorageKeys.absSignedInUser)
        AppStorageKeys.set(name, for: AppStorageKeys.absSignedInName)
    }

    /// Another sign-in at the same server, as `AuthViewModel.adopt` notes it.
    private func leave(_ person: ServerAddressSwitch.Person) {
        LeftAccounts(defaults: AppStorageKeys.store).note(person, server: server, change: AppStorageKeys.absAccountChanges(at: server), takesMarks: false)
        AppStorageKeys.noteABSAccountChange(at: server)
    }

    @Test("the account signed in when it was made is the same one, also once its user gets a name and under another spelling of the address")
    func theSameAccount() throws {
        signIn(at: server, user: nil)
        let stamp = try #require(AccountStamp.now(.audiobookshelf))
        #expect(stamp.verdict() == .same)
        signIn(at: server, user: "anna")
        #expect(stamp.verdict() == .same, "an account that got its name is a stranger")
        signIn(at: "http://ABS.example:80/", user: "anna")
        #expect(stamp.verdict() == .same && AccountStamp.now(.audiobookshelf)?.verdict() == .same)
    }

    @Test("another user is another one; while nobody can tell, and at another server, it waits")
    func anotherAndUnknown() throws {
        signIn(at: server, user: "anna")
        let stamp = try #require(AccountStamp.now(of: "li_book"))
        leave(.init(id: "anna"))
        AppStorageKeys.set(true, for: AppStorageKeys.absUserUnanswered)
        signIn(at: server, user: nil)
        #expect(stamp.verdict() == .unknown, "an open question reads as an answer")
        #expect(AccountStamp.now(.audiobookshelf)?.verdict() == .same, "what is made since the sign-in waits")
        AppStorageKeys.set(nil, for: AppStorageKeys.absUserUnanswered)
        signIn(at: server, user: "ben")
        #expect(stamp.verdict() == .another)
        signIn(at: "https://other.example", user: "anna")
        #expect(stamp.verdict() == .unknown)
        AppStorageKeys.set(nil, for: AppStorageKeys.absSignedInServer)
        #expect(stamp.verdict() == .unknown && AccountStamp.now(.audiobookshelf) == nil)
    }

    @Test("a person nobody named is told by the note of their sign-in", arguments: [("anna", true), ("ben", false)])
    func theNoteNamesThem(back: String, same: Bool) throws {
        signIn(at: server, user: nil)
        let stamp = try #require(AccountStamp.now(.audiobookshelf))
        leave(.init(name: "anna"))
        signIn(at: server, user: nil, name: back)
        #expect(stamp.verdict() == (same ? .same : .another))
        LeftAccounts(defaults: AppStorageKeys.store).changesTaken()
        #expect(stamp.verdict() == (same ? .same : .another), "the bookmarks took the name away from the rest")
    }

    @Test("what waits of an account nobody ever named goes out for nobody; its places are usable for the one who signs in by name, unless another person is noted at the server",
          arguments: [false, true])
    func nobodyNamed(anotherIsNoted: Bool) throws {
        if anotherIsNoted { leave(.init(id: "anna")) }
        signIn(at: server, user: nil)
        let stamp = try #require(AccountStamp.now(.audiobookshelf))
        leave(.init())
        #expect(stamp.verdict() == .unknown, "nobody has a name yet")
        signIn(at: server, user: "ben")
        #expect(stamp.verdict() == .unknown)
        let held = HeldStands(defaults: AppStorageKeys.store)
        #expect(held.lay(.init(backups: ["li_held": [7, RestoreAsksFirstTests.ago(10), 60]]), for: stamp))
        #expect(held.lay(.init(backups: ["li_nobody": [7, RestoreAsksFirstTests.ago(10), 60]]),
                         for: AccountStamp(service: .audiobookshelf, server: server, user: nil)))
        held.settle()
        #expect(ListeningStore.position("li_held") == (anotherIsNoted ? nil : 7))
        #expect(ListeningStore.position("li_nobody") == nil, "a place found to be nobody's is shown")
    }

    @Test("the music servers and gpodder tell their accounts by the name", arguments: [AccountStamp.Service.jellyfin, .subsonic, .gpodder])
    func theNamedAccounts(service: AccountStamp.Service) throws {
        let (address, name) = switch service {
        case .jellyfin: (AppStorageKeys.jellyfinServerURL, AppStorageKeys.jellyfinUsername)
        case .subsonic: (AppStorageKeys.subsonicServerURL, AppStorageKeys.subsonicUsername)
        default: (AppStorageKeys.gpodderServerURL, AppStorageKeys.gpodderUsername)
        }
        AppStorageKeys.set("https://music.example", for: address)
        AppStorageKeys.set("anna", for: name)
        let stamp = try #require(AccountStamp.now(service))
        AppStorageKeys.set("Anna ", for: name)
        #expect(stamp.verdict() == .same)
        AppStorageKeys.set("ben", for: name)
        #expect(stamp.verdict() == .another)
        AppStorageKeys.set("https://elsewhere.example", for: address)
        #expect(stamp.verdict() == .unknown)
    }

    @Test("a stamp comes back from its stored form, and a title of no server has none")
    func theStoredForm() throws {
        signIn(at: server, user: "anna")
        let stamp = try #require(AccountStamp.now(of: "abspod:show:one"))
        #expect(try JSONDecoder().decode(AccountStamp.self, from: JSONEncoder().encode(stamp)) == stamp)
        #expect(AccountStamp.now(of: "rss:episode") == nil && AccountStamp.now(of: "local:book") == nil)
    }

    @Test("a round ends with the account it runs for")
    func aRoundEndsWithItsAccounts() throws {
        signIn(at: server, user: "anna")
        let round = AccountRound(.audiobookshelf)
        try round.check()
        leave(.init(id: "anna"))
        #expect(round.holds, "the count alone ends nobody's round")
        signIn(at: server, user: "ben")
        #expect(!round.holds)
        #expect(throws: SignInLeft.self) { try round.check() }
        AppStorageKeys.set(nil, for: AppStorageKeys.absSignedInServer)
        let nobody = AccountRound(.audiobookshelf)
        #expect(nobody.holds)
        signIn(at: server, user: "ben")
        #expect(!nobody.holds, "a round of nobody writes for the one who signed in")
    }
}
#endif
