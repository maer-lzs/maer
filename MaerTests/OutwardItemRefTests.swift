// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import os
import Security
import Testing
@testable import Maer

/// The id a title carries out of the app: built from the owner register
/// and a salt of this device, never stored, no address in it.
struct OutwardItemRefTests {
    @Test("there and back is the identifier of the app, also with a dot and colon in the rest")
    func thereAndBack() throws {
        let ids = ["li_8a7f", "0b1c2d3e-aaaa-bbbb-cccc-1234567890ab", "a.b.c", "x-1/y:z"]
        let tagOf = OutwardServerTag.tagOf(owners: Self.owners(Dictionary(uniqueKeysWithValues: ids.map { ($0, Self.serverA) })),
                                           salt: Self.saltA)
        for id in ids {
            let ref = try #require(OutwardItemRef.ref(itemId: id, serverTag: tagOf(id)))
            let parts = try #require(OutwardItemRef.parts(of: ref))
            #expect(parts.kind == "abs")
            #expect(parts.rest == id, "the rest after the first two dots is the whole id: \(ref)")
            #expect(OutwardItemRef.itemId(ref: ref, tagOf: tagOf) == id)
            #expect(OutwardItemRef.ref(itemId: id, serverTag: tagOf(id)) == ref, "the same title gives the same outward id")
        }
    }

    @Test("without an owner, with a namespace or without a label there is no outward identifier")
    func nothingWithoutAnOwner() {
        let tagOf = OutwardServerTag.tagOf(owners: Self.owners(["a": Self.serverA]), salt: Self.saltA)
        #expect(tagOf("unowned") == nil)
        #expect(OutwardItemRef.ref(itemId: "unowned", serverTag: tagOf("unowned")) == nil)
        #expect(OutwardItemRef.ref(itemId: "rss:feed:guid", serverTag: tagOf("a")) == nil)
        #expect(OutwardItemRef.ref(itemId: "abspod:show:ep", serverTag: tagOf("a")) == nil)
        #expect(OutwardItemRef.ref(itemId: "a", serverTag: "not-a-tag") == nil)
        #expect(OutwardItemRef.ref(itemId: "", serverTag: tagOf("a")) == nil)
    }

    /// The label is a keyed hash of one name, and a list asks it per book.
    @Test("the label is worked out once per server, however many books ask")
    func theTagIsWorkedOutOncePerOwner() throws {
        var worked: [String] = []
        let books = Dictionary(uniqueKeysWithValues: (0..<40).map { ("book-\($0)", $0.isMultiple(of: 2) ? Self.serverA : Self.serverB) })
        let owners = Self.owners(books)
        let tagOf = OutwardServerTag.tagOf(owners: owners, salt: Self.saltA) { owner, salt in
            worked.append(owner)
            return OutwardServerTag.tag(owner: owner, salt: salt)
        }
        for (id, server) in books {
            #expect(tagOf(id) == OutwardServerTag.tag(owner: server, salt: Self.saltA), "\(id) carries the label of another server")
        }
        #expect(tagOf("unowned") == nil)
        #expect(worked.count == 2, "forty books of two servers worked out \(worked.count) labels")
    }

    @Test("two servers and two salts give two labels")
    func twoServersTwoSalts() throws {
        let tagA = try #require(OutwardServerTag.tag(owner: Self.serverA, salt: Self.saltA))
        let tagB = try #require(OutwardServerTag.tag(owner: Self.serverB, salt: Self.saltA))
        let otherDevice = try #require(OutwardServerTag.tag(owner: Self.serverA, salt: Self.saltB))
        #expect(tagA != tagB, "two servers, one salt")
        #expect(tagA != otherDevice, "one server, two devices")
        #expect(OutwardItemRef.isTag(tagA) && OutwardItemRef.isTag(tagB) && OutwardItemRef.isTag(otherDevice))
        #expect(OutwardItemRef.ref(itemId: "a", serverTag: tagA) != OutwardItemRef.ref(itemId: "a", serverTag: tagB))
    }

    @Test("a switch without a server switch keeps the label, a server switch does not")
    func theTagFollowsTheSwitchRule() throws {
        let tag = { (address: String) in OutwardServerTag.tag(owner: address, salt: Self.saltA) }
        let base = try #require(tag("https://books.example.org"))
        #expect(tag("http://books.example.org") == base, "the scheme is no other server")
        #expect(tag("https://books.example.org:443") == base, "the default port is no other server")
        #expect(tag("https://Books.Example.org/") == base, "case and a trailing slash are no other server")
        #expect(tag("https://books.example.com") != base, "another domain is another server")
        #expect(tag("https://books.example.org:13378") != base, "another port is another server")
        #expect(tag("https://books.example.org/abs") != base, "another path is another server")
        #expect(tag("") == nil)
    }

    @Test("the way back asks the register: a foreign label finds a book of this device")
    func theWayBackAsksTheRegister() throws {
        let tagOf = OutwardServerTag.tagOf(owners: Self.owners(["a": Self.serverA]), salt: Self.saltA)
        let otherDevice = try #require(OutwardServerTag.tag(owner: Self.serverA, salt: Self.saltB))
        let fromThere = try #require(OutwardItemRef.ref(itemId: "a", serverTag: otherDevice))
        #expect(OutwardItemRef.itemId(ref: fromThere, tagOf: tagOf) == "a",
                "a shortcut made on another device or before an address moved still names this book")
        let unknown = try #require(OutwardItemRef.ref(itemId: "gone", serverTag: otherDevice))
        #expect(OutwardItemRef.itemId(ref: unknown, tagOf: tagOf) == nil, "an id this device does not own")
        #expect(OutwardItemRef.itemId(ref: "a", tagOf: tagOf) == nil, "no outward id")
        #expect(OutwardItemRef.itemId(ref: "sub.\(otherDevice).a", tagOf: tagOf) == nil, "another kind")
        #expect(OutwardItemRef.itemId(ref: "abs.\(otherDevice).rss:feed:guid", tagOf: tagOf) == nil, "a rest with a namespace")
        #expect(OutwardItemRef.parts(of: "abs..a") == nil)
        #expect(OutwardItemRef.parts(of: "abs.tag.") == nil)
    }

    @Test("no address and no access in an outward identifier")
    func noAddressGoesOut() throws {
        let server = "https://reader:secret@books.example.org:13378/abs?token=abc"
        let tag = try #require(OutwardServerTag.tag(owner: server, salt: Self.saltA))
        let ref = try #require(OutwardItemRef.ref(itemId: "li_1", serverTag: tag))
        // Words with letters beyond hex: a tag is hex and cannot carry them by chance.
        for part in ["://", "@", "books", "example", "reader", "secret", "token"] {
            #expect(!ref.contains(part), "\(part) in \(ref)")
        }
    }

    @Test("a salt is created only when the keychain has none")
    func aSaltOnlyWhenThereIsNone() {
        let made = Data(repeating: 7, count: OutwardServerTag.saltLength)
        var written: [String] = []
        let fresh = OutwardServerTag.salt(read: { .missing }, write: { written.append($0); return true }, random: { made })
        #expect(fresh == made)
        #expect(written == [made.base64EncodedString()])

        let again = OutwardServerTag.salt(read: { .value(Secret(made.base64EncodedString())) },
                                          write: { written.append($0); return true }, random: { Self.saltB })
        #expect(again == made, "a stored salt is read, not replaced")
        #expect(written.count == 1)

        for read in [KeychainRead.unreadable, .undecodable, .value("not base64"), .value(Secret(Data([1, 2]).base64EncodedString()))] {
            let none = OutwardServerTag.salt(read: { read }, write: { written.append($0); return true }, random: { Self.saltB })
            #expect(none == nil, "\(read) gives no salt")
        }
        #expect(written.count == 1, "a keychain that cannot read writes no new salt")

        #expect(OutwardServerTag.salt(read: { .missing }, write: { _ in false }, random: { made }) == nil,
                "a salt that could not be written is not used")
    }

    /// A keychain in memory that two threads may ask at once; a read of
    /// the empty slot takes a moment, as the keychain's does.
    nonisolated final class SlowSlot: Sendable {
        private let stored = OSAllocatedUnfairLock<String?>(initialState: nil)
        func read() -> KeychainRead {
            guard let now = stored.withLock({ $0 }) else {
                Thread.sleep(forTimeInterval: 0.05)
                return .missing
            }
            return .value(Secret(now))
        }
        func write(_ value: String) -> Bool {
            stored.withLock { $0 = value }
            return true
        }
    }

    @Test("two first callers at once get one salt: the second does not replace the first one's")
    func twoFirstCallersGetOneSalt() {
        let slot = SlowSlot()
        let answers = NSLock()
        nonisolated(unsafe) var salts: [Data?] = []
        DispatchQueue.concurrentPerform(iterations: 2) { _ in
            let salt = OutwardServerTag.saltOnce(read: { slot.read() }, write: { slot.write($0) },
                                                 random: { Data((0..<OutwardServerTag.saltLength).map { _ in UInt8.random(in: .min ... .max) }) })
            answers.withLock { salts.append(salt) }
        }
        #expect(salts.count == 2)
        #expect(salts[0] != nil && salts[0] == salts[1], "two salts were made; ids handed out under the first no longer resolve")
    }

    /// That it is made by one caller at a time is held by the fence
    /// `theSaltIsMadeUnderTheLock`.
    @Test("the app's salt is made once, lies on this device only, and is neither made nor replaced while the keychain is locked", .ownStores)
    func theAppSaltIsMadeOnce() throws {
        let keychain = try #require(OwnStores.current).keychain
        keychain.lock()
        #expect(OutwardServerTag.appSalt() == nil)
        keychain.lock(false)
        #expect(keychain.accounts.isEmpty, "a locked keychain got a salt")
        let salt = try #require(OutwardServerTag.appSalt())
        #expect(salt.count == OutwardServerTag.saltLength)
        #expect(OutwardServerTag.appSalt() == salt, "a second question made a second salt")
        #expect(keychain.accounts == [OutwardServerTag.saltAccount])
        #expect(keychain.worlds(of: OutwardServerTag.saltAccount) == [false], "the salt travels")
        #expect(keychain.accessible(of: OutwardServerTag.saltAccount) == kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String,
                "a backup takes the salt to another device")
    }
}
#endif
