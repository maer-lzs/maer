// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Synchronization
import Testing
@testable import Maer

/// The moment and the account of a server's headers on the device: every
/// change notes a new moment, a removal stays as a tombstone, the headers
/// travel under the account they were set or arrived under.
struct ServerHeaderMomentsTests {
    typealias E = ServerHeaderTravel.Entry
    typealias Noted = ServerHeaderTravel.Noted

    /// The keychain items, shared by the devices of one Apple ID (iCloud).
    nonisolated final class Keychain: Sendable {
        struct State {
            var items: [String: String] = [:]
            var readable = true
            var takes = true
        }
        let state = Mutex(State())
    }

    /// One device: its directory, register, clock and account over a keychain.
    nonisolated final class Device: Sendable {
        struct State {
            var bases: [String] = []
            var moments: [String: Noted] = [:]
            var now: Double = 1_000
            var owner: String? = "anna"
        }
        let keychain: Keychain
        let state = Mutex(State())
        init(keychain: Keychain = Keychain()) { self.keychain = keychain }

        var keys: ServerHeaders.Keys {
            let keychain = keychain
            func items(_ prefix: String) -> @Sendable () -> [String: String]? {
                { keychain.state.withLock { $0.readable ? $0.items.filter { $0.key.hasPrefix(prefix) } : nil } }
            }
            return ServerHeaders.Keys(
                list: items(ServerHeaders.accountPrefix),
                write: { account, value in
                    keychain.state.withLock { state in
                        guard state.takes else { return false }
                        state.items[account] = value
                        return true
                    }
                },
                bases: { [self] in state.withLock { $0.bases } },
                setBases: { [self] bases in state.withLock { $0.bases = bases } },
                moments: { [self] in state.withLock { $0.moments } },
                setMoments: { [self] moments in state.withLock { $0.moments = moments } },
                momentItems: items(ServerHeaderTravel.momentPrefix),
                now: { [self] in state.withLock { $0.now } },
                owner: { [self] in state.withLock { $0.owner } })
        }

        func run<T>(_ body: () throws -> T) rethrows -> T {
            try ServerHeaders.$witness.withValue(keys) { try body() }
        }
        func at(_ now: Double, owner: String? = "anna") { state.withLock { $0.now = now; $0.owner = owner } }
        var moments: [String: Noted] { state.withLock { $0.moments } }
    }

    static let base = URL(string: "https://music.example.test/sub")!
    static var server: String { ServerHeaderRule.key(base)! }
    static var entryKey: String { ServerHeaderTravel.prefix + server }
    static let gate = ServerHeaderRule.Header(name: "X-Gate", value: "tor-7")
    static let other = ServerHeaderRule.Header(name: "X-Gate", value: "tor-8")

    @Test("setting headers notes the moment and the account of the server")
    func aSetNotesMomentAndAccount() {
        let device = Device()
        #expect(device.run { ServerHeaders.set([Self.gate], for: Self.base) })
        #expect(device.moments[Self.server] == Noted(t: 1_000, o: "anna"))
    }

    @Test("emptying notes a newer moment, the server stays and travels as an empty list")
    func emptyingIsATombstone() {
        let device = Device()
        device.run { _ = ServerHeaders.set([Self.gate], for: Self.base) }
        device.at(2_000)
        device.run { _ = ServerHeaders.set([], for: Self.base) }
        #expect(device.moments[Self.server] == Noted(t: 2_000, o: "anna"))
        #expect(device.run { ServerHeaders.travelling(owner: "anna") } == [Self.entryKey: E(headers: [], at: 2_000)])
    }

    @Test("forgetting the server notes a newer moment and a tombstone, also for an item under an old spelling")
    func forgettingIsATombstone() throws {
        let device = Device()
        let suite = "header-moments-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let value = String(decoding: try JSONEncoder().encode([Self.gate]), as: UTF8.self)
        device.keychain.state.withLock { $0.items[ServerHeaders.accountPrefix + "https://Music.example.test/sub/"] = value }
        device.at(3_000)
        device.run { ServerHeaders.forget(KnownServer(url: Self.base.absoluteString, service: .subsonic, lastSuccessAt: 0), defaults: defaults) }
        #expect(device.keychain.state.withLock { $0.items.keys.filter { $0.hasPrefix(ServerHeaders.accountPrefix) } }.isEmpty)
        #expect(device.moments[Self.server] == Noted(t: 3_000, o: "anna"))
        #expect(device.run { ServerHeaders.travelling(owner: "anna") }?[Self.entryKey] == E(headers: [], at: 3_000))
    }

    @Test("a move notes the new address with its moment and headers, the old one with a tombstone")
    func aMoveNotesBoth() throws {
        let device = Device()
        let moved = try #require(URL(string: "https://neu.example.test/sub"))
        device.run { _ = ServerHeaders.set([Self.gate], for: Self.base) }
        device.at(4_000)
        #expect(device.run { ServerHeaders.move(from: Self.base, to: moved) } == .moved)
        let travelling = device.run { ServerHeaders.travelling(owner: "anna") }
        #expect(travelling?[ServerHeaderTravel.prefix + ServerHeaderRule.key(moved)!] == E(headers: [Self.gate], at: 4_000))
        #expect(travelling?[Self.entryKey] == E(headers: [], at: 4_000))
    }

    @Test("the headers travel under the account they were set under; set again under another, they travel there")
    func theHeadersTravelUnderTheirAccount() {
        let device = Device()
        device.run { _ = ServerHeaders.set([Self.gate], for: Self.base) }
        device.at(2_000, owner: "bert")
        #expect(device.run { ServerHeaders.travelling(owner: "bert") }?[Self.entryKey] == nil, "bert's block carries anna's server")
        device.run { _ = ServerHeaders.set([Self.gate], for: Self.base) }
        #expect(device.run { ServerHeaders.travelling(owner: "bert") }?[Self.entryKey] == E(headers: [Self.gate], at: 2_000))
    }

    @Test("an arrival lays down only what is newer, with its own moment, under the account now; a newer tombstone removes")
    func anArrivalTakesOnlyTheNewer() {
        let device = Device()
        device.run { _ = ServerHeaders.set([Self.gate], for: Self.base) }
        device.at(9_000, owner: "anna")
        device.run { ServerHeaders.arrive([Self.entryKey: E(headers: [Self.other], at: 1_000)]) }
        #expect(device.run { ServerHeaders.stored(for: Self.base) } == [Self.gate], "an equal moment replaced the headers")
        device.run { ServerHeaders.arrive([Self.entryKey: E(headers: [Self.other], at: 5_000)]) }
        #expect(device.run { ServerHeaders.stored(for: Self.base) } == [Self.other])
        #expect(device.moments[Self.server] == Noted(t: 5_000, o: "anna"), "the arrival took another moment")
        device.run { ServerHeaders.arrive([Self.entryKey: E(headers: [Self.gate], at: 4_000)]) }
        #expect(device.run { ServerHeaders.stored(for: Self.base) } == [Self.other], "an older one replaced the headers")
        device.run { ServerHeaders.arrive([Self.entryKey: E(headers: [], at: 6_000)]) }
        #expect(device.run { ServerHeaders.stored(for: Self.base) } == [])
        #expect(device.moments[Self.server] == Noted(t: 6_000, o: "anna"), "the tombstone left the directory")
    }

    @Test("a keychain that cannot be read travels nothing, never an empty list, and takes nothing")
    func anUnreadableKeychainTravelsNothing() {
        let device = Device()
        device.run { _ = ServerHeaders.set([Self.gate], for: Self.base) }
        device.keychain.state.withLock { $0.readable = false }
        #expect(device.run { ServerHeaders.travelling(owner: "anna") } == nil)
        let before = device.moments
        device.run { ServerHeaders.arrive([Self.entryKey: E(headers: [Self.other], at: 9_000)]) }
        device.keychain.state.withLock { $0.readable = true }
        #expect(device.run { ServerHeaders.stored(for: Self.base) } == [Self.gate])
        #expect(device.moments == before)
    }

    @Test("the directory carries no header's value and stays on the device")
    func theDirectoryCarriesNoValue() throws {
        let device = Device()
        let secret = ServerHeaderRule.Header(name: "X-Key", value: "wert-\(UUID().uuidString.prefix(8))")
        device.run { _ = ServerHeaders.set([secret], for: Self.base) }
        #expect(!device.moments.isEmpty, "the precondition: the set noted the server")
        let written = String(decoding: try JSONEncoder().encode(device.moments), as: UTF8.self)
        #expect(!written.contains(secret.value) && !written.contains(secret.name))
        #expect(UserChoiceCatalog.statics[AppStorageKeys.serverHeaderMoments] == .machine)
    }

    @Test("headers set without an account go to the first account with their moment; an item without a moment travels with zero")
    func theFirstAccountTakesThem() {
        let device = Device()
        device.at(1_500, owner: nil)
        device.run { _ = ServerHeaders.set([Self.gate], for: Self.base) }
        let old = URL(string: "https://alt.example.test")!
        let value = String(decoding: (try? JSONEncoder().encode([Self.other])) ?? Data(), as: UTF8.self)
        device.keychain.state.withLock { $0.items[ServerHeaders.account(for: old)] = value }
        device.at(2_000, owner: "anna")
        let travelling = device.run { ServerHeaders.travelling(owner: "anna") }
        #expect(travelling?[Self.entryKey] == E(headers: [Self.gate], at: 1_500))
        #expect(travelling?[ServerHeaderTravel.prefix + ServerHeaderRule.key(old)!] == E(headers: [Self.other], at: 0))
    }

    @Test("a removal that arrived over the choices takes the moment of the statement, not now")
    func anAdoptedRemovalTakesItsMoment() throws {
        let device = Device()
        let suite = "header-moments-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        device.run { _ = ServerHeaders.set([Self.gate], for: Self.base) }
        device.at(9_000)
        device.run { ServerHeaders.forget(KnownServer(url: Self.base.absoluteString, service: .subsonic, lastSuccessAt: 0),
                                          defaults: defaults, at: 1_200) }
        #expect(device.moments[Self.server]?.t == 1_200)
    }

    @Test("a server forgotten on another device is a tombstone here with the moment of that removal, not of its arrival")
    @MainActor func theAdoptionHandsItsMoment() {
        let own = OwnDefaults()
        defer { own.remove() }
        let device = Device()
        device.run { _ = ServerHeaders.set([Self.gate], for: Self.base) }
        let cloud = UserChoiceFakeCloud()
        let statement = UserChoiceCatalog.knownServerPrefix + "subsonic|" + Self.base.absoluteString
        cloud.storage[UserChoiceCloudSync.blobKey] = [statement: UserChoiceEntry(value: nil, t: 5_000).plist]
        let sync = UserChoiceCloudSync(defaults: own.defaults, cloud: cloud, syncEnabled: { true },
                                       now: { 9_000 }, idFormSettled: { true })
        device.at(9_000)
        device.run { sync.reconcile() }
        #expect(device.moments[Self.server] == Noted(t: 5_000, o: "anna"))
        #expect(device.run { ServerHeaders.travelling(owner: "anna") }?[Self.entryKey] == E(headers: [], at: 5_000))
    }

    // MARK: The moment in the iCloud keychain

    @Test("a set lays a moment item beside the headers: the moment and the hash of the headers, never a value")
    func aSetLaysTheMomentItem() throws {
        let device = Device()
        device.run { _ = ServerHeaders.set([Self.gate], for: Self.base) }
        let raw = try #require(device.keychain.state.withLock { $0.items[ServerHeaderTravel.momentPrefix + Self.server] })
        let item = try JSONDecoder().decode(ServerHeaderTravel.MomentItem.self, from: Data(raw.utf8))
        #expect(item == ServerHeaderTravel.MomentItem(t: 1_000, d: ServerHeaderTravel.digest([Self.gate])))
        #expect(!raw.contains(Self.gate.value) && !raw.contains(Self.gate.name))
    }

    @Test("a moment item that arrived before its value does not count; once both arrived, the newer counts")
    func theMomentItemCountsOnlyWithItsValue() {
        let early = ServerHeaderTravel.MomentItem(t: 5_000, d: ServerHeaderTravel.digest([Self.other]))
        #expect(ServerHeaderTravel.moment(own: 1_000, item: early, current: [Self.gate]) == 1_000,
                "the new moment counted for the old value")
        #expect(ServerHeaderTravel.moment(own: 1_000, item: early, current: [Self.other]) == 5_000)
        #expect(ServerHeaderTravel.moment(own: 7_000, item: early, current: [Self.other]) == 7_000, "an older item won")
        #expect(ServerHeaderTravel.moment(own: 1_000, item: nil, current: [Self.gate]) == 1_000)
    }

    @Test("an iPhone that got new headers over iCloud carries them with their moment from the item")
    func anICloudArrivalCarriesItsMoment() {
        let keychain = Keychain()
        let phone = Device(keychain: keychain)
        let pad = Device(keychain: keychain)
        pad.run { _ = ServerHeaders.set([Self.gate], for: Self.base) }
        phone.at(6_000)
        phone.run { _ = ServerHeaders.set([Self.other], for: Self.base) }
        #expect(pad.run { ServerHeaders.travelling(owner: "anna") }?[Self.entryKey] == E(headers: [Self.other], at: 6_000))
    }

    // MARK: What stays as it is

    @Test("a set the keychain does not take says false and notes no moment")
    func aSetNotTakenNotesNothing() {
        let device = Device()
        device.keychain.state.withLock { $0.takes = false }
        #expect(!device.run { ServerHeaders.set([Self.gate], for: Self.base) })
        #expect(device.moments.isEmpty)
    }
}
#endif
