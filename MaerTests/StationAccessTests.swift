// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Security
import Testing
@testable import Maer

/// A station entered with a name and a password in its address keeps them in
/// the keychain of this device. The lists, the statements to the other
/// devices and what they send back carry the address alone.
@MainActor
@Suite(.ownStores)
struct StationAccessTests {
    private static let bare = "https://radio.example.test:8443/live"
    private static let withAccess = "https://anna:ge%3Aheim@radio.example.test:8443/live"
    private static let id = "radio:manual:one"

    private func station(_ address: String, id: String = StationAccessTests.id) -> RadioStation {
        RadioStation(id: id, name: "One", streamURL: address)
    }

    /// The lists of the device, as they lie.
    private var stored: String {
        [RadioStore.manualKey, RadioStore.favoritesKey, RadioStore.recentsKey, RadioStore.mostPlayedKey]
            .map { AppStorageKeys.store.data(forKey: $0).map { String(decoding: $0, as: UTF8.self) } ?? "" }.joined()
    }

    /// A list as an earlier build wrote it.
    private func lay(_ station: RadioStation, _ key: String) throws {
        AppStorageKeys.store.set(try JSONEncoder().encode([station]), forKey: key)
    }

    private func headers(_ to: String = StationAccessTests.bare) throws -> [String: String]? {
        RadioProvider().streamAuthHeaders(forItemId: Self.id, to: try #require(URL(string: to)))
    }

    private let basic = "Basic " + Data("anna:ge:heim".utf8).base64EncodedString()

    @Test("a station entered with a sign-in is listed without it, and the keychain of this device holds it")
    func aNewStation() throws {
        RadioStore.addManual(station(Self.withAccess))
        #expect(RadioStore.manualStations().map(\.streamURL) == [Self.bare])
        #expect(!stored.contains("anna") && !stored.contains("heim"), "a list holds the sign-in")
        let made = try #require(KeychainStore.made(withPrefix: StationAccess.account(Self.id)))
        #expect(made.values.flatMap { $0 }.map(\.synchronizable) == [false], "the sign-in is not on this device alone")
    }

    @Test("the stream carries the sign-in at its own host, and at no other address")
    func theStreamCarriesIt() async throws {
        RadioStore.addManual(station(Self.withAccess))
        let detail = try await RadioProvider().fetchItemDetail(itemId: Self.id)
        #expect(detail.media.tracks?.first?.contentUrl == Self.bare)
        #expect(try headers() == ["Authorization": basic])
        #expect(try headers("https://other.example.test/live") == [:], "another host got it")
        #expect(try headers("http://radio.example.test:8443/live") == [:], "it went down to http")
    }

    @Test("no statement carries the sign-in, whichever list the station is of", arguments: [true, false])
    func theStatementIsBare(keychainTakesIt: Bool) throws {
        if !keychainTakesIt { try #require(OwnStores.current).keychain.refuseWrites(errSecInteractionNotAllowed) }
        guard case .data(let sent)? = UserChoiceCloudSync.stationValue(station(Self.withAccess)) else {
            Issue.record("no statement")
            return
        }
        #expect(try JSONDecoder().decode(RadioStation.self, from: sent).streamURL == Self.bare)
    }

    @Test("an update takes the sign-in out of every list, the station plays on, and its statements go out again")
    func theUpdate() throws {
        for key in [RadioStore.manualKey, RadioStore.favoritesKey, RadioStore.recentsKey, RadioStore.mostPlayedKey] {
            try lay(station(Self.withAccess), key)
        }
        var restated: [String] = []
        StationAccess.takeOut { prefix, station in
            restated.append(prefix)
            #expect(station.streamURL == Self.bare)
        }
        #expect(!stored.contains("anna") && stored.contains("radio.example.test"), "a list holds the sign-in")
        #expect(try headers() == ["Authorization": basic], "the station asks for a sign-in after the update")
        #expect(Set(restated) == [UserChoiceCatalog.manualStationPrefix, UserChoiceCatalog.favoritePrefix, UserChoiceCatalog.recentStationPrefix])
        restated = []
        StationAccess.takeOut { prefix, _ in restated.append(prefix) }
        #expect(restated.isEmpty, "every start sends it anew")
    }

    @Test("a keychain that takes nothing leaves the station as it was, and the next start catches up")
    func theKeychainRefuses() throws {
        try lay(station(Self.withAccess), RadioStore.manualKey)
        let keychain = try #require(OwnStores.current).keychain
        keychain.refuseWrites(errSecInteractionNotAllowed)
        StationAccess.takeOut { _, _ in }
        #expect(RadioStore.manualStations().map(\.streamURL) == [Self.withAccess], "the sign-in is gone")
        keychain.refuseWrites(errSecSuccess)
        StationAccess.takeOut { _, _ in }
        #expect(RadioStore.manualStations().map(\.streamURL) == [Self.bare])
        #expect(try headers() == ["Authorization": basic])
    }

    /// A store of the choices beside the key-value one: it holds what it gets.
    private final class DocumentCarrier: ChoiceCarrier {
        let name = "document"
        var blob: [String: Any] = [:]
        func loadBlob() -> [String: Any] { blob }
        func storeBlob(_ blob: [String: Any]) { self.blob = blob }
        func flush() {}
        func start(onChange: @escaping @MainActor () -> Void) {}
        func stop() {}
    }

    /// The three statements of an earlier build, with the sign-in, and the
    /// removal of a fourth station.
    private func earlierDocument() throws -> [String: Any] {
        let value = UserChoiceValue.data(try JSONEncoder().encode(station(Self.withAccess)))
        var blob: [String: Any] = [UserChoiceCatalog.manualStationPrefix + "radio:manual:gone": UserChoiceEntry(value: nil, t: 5_000).plist]
        for prefix in [UserChoiceCatalog.manualStationPrefix, UserChoiceCatalog.favoritePrefix, UserChoiceCatalog.recentStationPrefix] {
            blob[prefix + Self.id] = UserChoiceEntry(value: value, t: 5_000).plist
        }
        return blob
    }

    /// The addresses of the stations a document names.
    private func addresses(_ blob: [String: Any]) -> [String] {
        blob.values.compactMap { raw in
            guard case .data(let data)? = UserChoiceEntry.from(plist: raw)?.value else { return nil }
            return try? JSONDecoder().decode(RadioStation.self, from: data).streamURL
        }
    }

    @Test("an update with the sync off leaves no sign-in in the document: the first round after it is switched on takes it out, whatever carries it",
          arguments: [true, false])
    func theDocumentLosesItLater(keyValue: Bool) throws {
        let own = AppStorageKeys.store, cloud = UserChoiceFakeCloud(), document = DocumentCarrier()
        for key in [RadioStore.manualKey, RadioStore.favoritesKey, RadioStore.recentsKey] { try lay(station(Self.withAccess), key) }
        if keyValue { cloud.storage[UserChoiceCloudSync.blobKey] = try earlierDocument() } else { document.blob = try earlierDocument() }
        var isOn = false
        let sync = UserChoiceCloudSync(defaults: own, cloud: cloud, carrier: keyValue ? nil : document, syncEnabled: { isOn },
                                       now: { 9_000 }, stamps: ChoiceStampRows.matching(own), idFormSettled: { true })
        func held() -> [String: Any] { keyValue ? cloud.storage[UserChoiceCloudSync.blobKey] as? [String: Any] ?? [:] : document.blob }
        sync.start()
        #expect(!stored.contains("anna"), "the precondition: the lists are bare")
        #expect(addresses(held()).contains(Self.withAccess), "the precondition: the switch is off and the document is as it was")
        isOn = true
        sync.reconcile()
        #expect(addresses(held()) == [Self.bare, Self.bare, Self.bare], "the sign-in stays in the document")
        #expect(UserChoiceEntry.from(plist: held()[UserChoiceCatalog.manualStationPrefix + "radio:manual:gone"])?.value == nil)
        #expect(RadioStore.manualStations().map(\.streamURL) == [Self.bare] && RadioStore.favorites().map(\.streamURL) == [Self.bare])
        #expect(try headers() == ["Authorization": basic], "the station lost its sign-in here")
    }

    @Test("the key-value blob beside another store loses the sign-ins of stations, each statement at its own time")
    func theFoldedBlobLosesThem() throws {
        let cloud = UserChoiceFakeCloud()
        cloud.storage[UserChoiceCloudSync.blobKey] = try earlierDocument()
        let carrier = KeyValueChoiceCarrier(store: cloud)
        carrier.start(onChange: {})
        defer { carrier.stop() }
        let blob = carrier.loadBlob()
        #expect(addresses(blob) == [Self.bare, Self.bare, Self.bare])
        #expect(blob.count == 4 && blob.values.allSatisfy { UserChoiceEntry.from(plist: $0)?.t == 5_000 }, "a statement moved to another time")
    }

    @Test("what another device sends takes no sign-in from here and brings none")
    func theOtherDevice() throws {
        // An earlier build sends the station with its sign-in.
        guard case .station(let sent) = StationStatement.read(UserChoiceCloudSync.stationValue(station(Self.bare)).flatMap { _ in
            (try? JSONEncoder().encode(station(Self.withAccess))).map(UserChoiceValue.data)
        }) else {
            Issue.record("the statement does not read")
            return
        }
        RadioStore.addManualAdopted(sent)
        #expect(RadioStore.manualStations().map(\.streamURL) == [Self.bare])
        #expect(try headers() == [:], "the sign-in of another device is held here")
        // The station of this device, its sign-in still in the address, and a bare statement.
        try lay(station(Self.withAccess), RadioStore.manualKey)
        RadioStore.addManualAdopted(station(Self.bare))
        #expect(RadioStore.manualStations().map(\.streamURL) == [Self.bare])
        #expect(try headers() == ["Authorization": basic], "a statement from elsewhere took the sign-in")
    }

    @Test("a bare statement never replaces an address whose sign-in the keychain did not take")
    func aBareStatementWaits() throws {
        try lay(station(Self.withAccess), RadioStore.manualKey)
        try #require(OwnStores.current).keychain.refuseWrites(errSecInteractionNotAllowed)
        RadioStore.addManualAdopted(station(Self.bare))
        #expect(RadioStore.manualStations().map(\.streamURL) == [Self.withAccess], "the sign-in is gone")
    }

    @Test("the sign-in goes with the last list that names the station")
    func theRemoval() throws {
        RadioStore.addManual(station(Self.withAccess))
        RadioStore.recordRecent(try #require(RadioStore.manualStations().first))
        RadioStore.removeManual(Self.id)
        #expect(try headers() == ["Authorization": basic], "the station still stands in a list")
        RadioStore.removeRecent(id: Self.id)
        #expect(KeychainStore.read(forKey: StationAccess.account(Self.id)) == .missing, "a sign-in without a station stays")
    }

    /// Another device names another address for the station of this one.
    private func moves(from: String, to: String) throws -> [String: String]? {
        RadioStore.addManual(station(from))
        RadioStore.addManualAdopted(station(to))
        try #require(RadioStore.manualStations().map(\.streamURL) == [to], "the precondition: the address is taken over")
        return try headers(to)
    }

    @Test("a station whose address names another server takes no sign-in along, and is asked for one anew", .timeLimit(.minutes(1)))
    func anotherServerGetsNothing() async throws {
        #expect(try moves(from: Self.withAccess, to: "https://other.example.test/live") == [:], "the sign-in went to another server")
        RadioStore.addManualAdopted(station(Self.bare))
        #expect(try headers() == ["Authorization": basic], "the sign-in is gone at its own server")
        let server = try await LoopbackServer.start { _ in .answer(.status(401)) }
        defer { server.stop() }
        RadioStore.addManualAdopted(station(server.url("/live").absoluteString))
        #expect(await RadioProvider().asksForSignIn(itemId: Self.id), "nobody asks for the sign-in of the new server")
        #expect(server.requests.allSatisfy { $0.header("Authorization") == nil }, "the sign-in went to another server")
    }

    @Test("the same server keeps the sign-in from http to https, and not the other way", arguments: [true, false])
    func theSameServer(upwards: Bool) throws {
        let (http, https) = ("http://radio.example.test/live", "https://radio.example.test/live")
        let entered = (upwards ? http : https).replacingOccurrences(of: "://", with: "://anna:ge%3Aheim@")
        #expect(try moves(from: entered, to: upwards ? https : http) == (upwards ? ["Authorization": basic] : [:]))
    }

    @Test("a sign-in entered for a public http address asks first, until the question gave its consent", arguments: [
        ("http://radio.example.test/live", true), ("https://radio.example.test/live", false), ("http://192.168.1.5/live", false),
    ])
    func itAsksBeforePlainHTTP(address: String, asks: Bool) {
        #expect(StationAccess.asksFirst(address, user: "anna", password: "word") == asks)
        #expect(!StationAccess.asksFirst(address, user: "", password: ""), "nothing is sent, and it asks")
        CleartextConsent.giveOrigin(address)
        #expect(!StationAccess.asksFirst(address, user: "anna", password: "word"), "it asks again")
    }

    @Test("a sign-in from before the update goes on over http without a question")
    func theOldOneGoesOn() throws {
        let address = "http://radio.example.test/live"
        try lay(station("http://anna:ge%3Aheim@radio.example.test/live"), RadioStore.manualKey)
        StationAccess.takeOut { _, _ in }
        #expect(try headers(address) == ["Authorization": basic])
    }

    @Test("empty fields take the sign-in away")
    func emptyFieldsTakeItAway() throws {
        RadioStore.addManual(station(Self.withAccess))
        #expect(StationAccess.set(station(Self.bare), user: "", password: ""))
        #expect(KeychainStore.read(forKey: StationAccess.account(Self.id)) == .missing, "an empty sign-in is held")
        #expect(try headers() == [:])
    }

    @Test("a station without a sign-in stays as it is, and nothing is sent", arguments: ["https://radio.example.test/live?mail=a@b", "http://radio.example.test/a@b"])
    func anOpenStation(address: String) throws {
        try lay(station(address), RadioStore.manualKey)
        let before = AppStorageKeys.store.data(forKey: RadioStore.manualKey)
        StationAccess.takeOut { _, _ in Issue.record("an open station is sent again") }
        #expect(AppStorageKeys.store.data(forKey: RadioStore.manualKey) == before)
        #expect(try headers(address) == [:])
        #expect(KeychainStore.read(forKey: StationAccess.account(Self.id)) == .missing)
    }

    @Test("a station whose server asks for a sign-in says so, and plays once it is entered", .timeLimit(.minutes(1)))
    func theServerAsks() async throws {
        let wanted = basic
        let server = try await LoopbackServer.start { request in
            request.header("Authorization") == wanted ? .answer(.status(200)) : .answer(.status(401))
        }
        defer { server.stop() }
        RadioStore.addManual(station(server.url("/live").absoluteString))
        let provider = RadioProvider()
        #expect(await provider.asksForSignIn(itemId: Self.id), "the 401 is not told from a station that is away")
        #expect(StationAccess.set(station(server.url("/live").absoluteString), user: "anna", password: "ge:heim"))
        #expect(await !provider.asksForSignIn(itemId: Self.id))
        #expect(try headers(server.url("/live").absoluteString) == ["Authorization": wanted])
    }
}
#endif
