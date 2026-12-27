// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Security
import Testing
@testable import Maer

/// iCloud off in Mär: nothing goes out over iCloud and nothing comes in from
/// there, what lies here stays usable, and no other device loses anything.
/// Another device is what stands in the iCloud keychain here.
@MainActor
@Suite(.ownStores)
struct ICloudOffTests {
    /// The two classes of items the person's Apple devices share.
    enum Kind: String, CaseIterable, Sendable {
        case feed, headers

        var family: SharedKeychain.Family { self == .feed ? PodcastFeedAuth.family : ServerHeaders.family }
        var account: String { family.prefix + rest }
        var momentAccount: String { family.momentPrefix + rest }
        private var rest: String { self == .feed ? "feed-key" : ServerHeaderRule.key(ICloudOffTests.base)! }

        /// The item's bytes for a secret.
        func value(_ secret: String) -> String {
            switch self {
            case .feed: return "anna\n\(secret)"
            case .headers:
                let headers = [ServerHeaderRule.Header(name: "X-Gate", value: secret)]
                return String(decoding: try! JSONEncoder().encode(headers), as: UTF8.self)
            }
        }
    }

    nonisolated static let base = URL(string: "https://books.example.test/abs")!

    private func onDevice<T>(at ms: Double = 1_000, _ body: () -> T) -> T {
        var keys = ServerHeaders.device
        keys.now = { ms }
        return ServerHeaders.$witness.withValue(keys, operation: body)
    }

    /// The secret as the app reads it here.
    private func held(_ kind: Kind) -> String? {
        switch kind {
        case .feed: return PodcastFeedAuth.credentials(feedKey: "feed-key")?.password
        case .headers: return onDevice { ServerHeaders.stored(for: Self.base)?.first?.value }
        }
    }

    /// The person enters a secret, or removes it with nil.
    private func enter(_ kind: Kind, _ secret: String?, at ms: Double) {
        switch kind {
        case .feed:
            PodcastFeedAuth.set(feedKey: "feed-key", user: secret == nil ? "" : "anna", password: secret ?? "",
                                now: Date(timeIntervalSince1970: ms / 1000))
        case .headers:
            let headers = secret.map { [ServerHeaderRule.Header(name: "X-Gate", value: $0)] } ?? []
            onDevice(at: ms) { _ = ServerHeaders.set(headers, for: Self.base) }
        }
    }

    // MARK: What the other devices see

    private func query(_ account: String, shared: Bool) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: KeychainStore.service,
         kSecAttrAccount as String: account, kSecAttrSynchronizable as String: shared ? kCFBooleanTrue! : kCFBooleanFalse!]
    }

    private func item(_ account: String, shared: Bool) -> String? {
        var query = query(account, shared: shared)
        query[kSecReturnData as String] = true
        return (KeychainCalls.current.copy(query as CFDictionary).result as? Data).map { String(decoding: $0, as: UTF8.self) }
    }

    /// The secret in the iCloud keychain. The headers are read, not compared
    /// as bytes: their fields have no fixed order.
    private func shared(_ kind: Kind) -> String? {
        guard let raw = item(kind.account, shared: true) else { return nil }
        switch kind {
        case .feed: return CredentialLine.split(raw)?.password
        case .headers: return (try? JSONDecoder().decode([ServerHeaderRule.Header].self, from: Data(raw.utf8)))?.first?.value
        }
    }

    /// Another device writes the shared item, a build from before without a moment.
    private func otherDevice(_ kind: Kind, writes secret: String?, at ms: Double?) {
        func put(_ account: String, _ value: String?) {
            _ = KeychainCalls.current.delete(query(account, shared: true) as CFDictionary)
            if let value {
                var add = query(account, shared: true)
                add[kSecValueData as String] = Data(value.utf8)
                #expect(KeychainCalls.current.add(add as CFDictionary) == errSecSuccess)
            }
        }
        let value = secret.map(kind.value)
        put(kind.account, value)
        if let ms { put(kind.momentAccount, kind.family.moment(of: value, at: ms)) }
    }

    private func iCloud(_ on: Bool) {
        AppStorageKeys.set(on, for: AppStorageKeys.podcastICloudSync)
        SharedKeychain.followWay(by: "witness")
    }

    private func signIn() {
        #expect(MaerSyncSignIn.store(MaerSyncAccess(baseURL: URL(string: "https://sync.example.test")!, token: "probe"), owner: "probe"))
    }

    // MARK: Off

    @Test("off: a new secret stays on this device", arguments: Kind.allCases)
    func aNewSecretStaysHere(_ kind: Kind) {
        iCloud(false)
        enter(kind, "new", at: 2_000)
        #expect(held(kind) == "new")
        #expect(shared(kind) == nil && item(kind.momentAccount, shared: true) == nil, "it went into the iCloud keychain")
    }

    @Test("off: a shared secret stays usable here, and the other devices keep theirs", arguments: Kind.allCases)
    func switchingOffTakesNothingAway(_ kind: Kind) {
        enter(kind, "both", at: 1_000)
        #expect(shared(kind) == "both", "the precondition: it travels")
        iCloud(false)
        #expect(held(kind) == "both")
        #expect(shared(kind) == "both", "the other devices lost it")
    }

    @Test("off: what another device changes, adds or deletes does not arrive", arguments: Kind.allCases)
    func nothingArrives(_ kind: Kind) {
        enter(kind, "both", at: 1_000)
        iCloud(false)
        otherDevice(kind, writes: "theirs", at: 5_000)
        #expect(held(kind) == "both", "the change of another device arrived")
        otherDevice(kind, writes: nil, at: nil)
        #expect(held(kind) == "both", "the deletion of another device arrived")
        enter(kind, nil, at: 6_000)
        otherDevice(kind, writes: "again", at: 7_000)
        #expect(held(kind) == nil, "a secret of another device arrived")
    }

    @Test("off: a secret removed here stays with the other devices", arguments: Kind.allCases)
    func aRemovalStaysHere(_ kind: Kind) {
        enter(kind, "both", at: 1_000)
        iCloud(false)
        enter(kind, nil, at: 2_000)
        #expect(held(kind) == nil)
        #expect(shared(kind) == "both", "the other devices lost it")
    }

    // MARK: On again

    @Test("on again: the newer secret stands everywhere, whoever wrote it", arguments: Kind.allCases, [true, false])
    func theNewerStands(_ kind: Kind, ownIsNewer: Bool) {
        enter(kind, "both", at: 1_000)
        iCloud(false)
        enter(kind, "mine", at: ownIsNewer ? 9_000 : 3_000)
        otherDevice(kind, writes: "theirs", at: 5_000)
        iCloud(true)
        let newer = ownIsNewer ? "mine" : "theirs"
        #expect(held(kind) == newer && shared(kind) == newer)
        #expect(item(kind.account, shared: false) == nil, "two items stand side by side")
    }

    @Test("on again: a removal here counts against an older secret, a newer one comes back", arguments: Kind.allCases, [true, false])
    func aRemovalCountsByItsMoment(_ kind: Kind, removalIsNewer: Bool) {
        enter(kind, "both", at: 1_000)
        iCloud(false)
        enter(kind, nil, at: removalIsNewer ? 9_000 : 3_000)
        otherDevice(kind, writes: "theirs", at: 5_000)
        iCloud(true)
        #expect(held(kind) == (removalIsNewer ? nil : "theirs"))
        #expect(shared(kind) == (removalIsNewer ? nil : "theirs"))
    }

    @Test("on again: a removal at another device counts against an older secret here", arguments: Kind.allCases)
    func aRemovalElsewhereCounts(_ kind: Kind) {
        enter(kind, "both", at: 1_000)
        iCloud(false)
        otherDevice(kind, writes: nil, at: 5_000)
        iCloud(true)
        #expect(held(kind) == nil && shared(kind) == nil)
    }

    @Test("on again: an item without a moment beats none with one, and one that vanished without a word comes back", arguments: Kind.allCases)
    func withoutAMomentNothingIsBeaten(_ kind: Kind) {
        enter(kind, "both", at: 1_000)
        iCloud(false)
        enter(kind, "mine", at: 2_000)
        otherDevice(kind, writes: "old build", at: nil)
        iCloud(true)
        #expect(held(kind) == "mine" && shared(kind) == "mine")
        iCloud(false)
        otherDevice(kind, writes: nil, at: nil)
        iCloud(true)
        #expect(held(kind) == "mine" && shared(kind) == "mine")
    }

    // MARK: Mär Sync

    @Test("the sign-in at Mär Sync leaves the shared secret, the sign-out brings the newer one", arguments: Kind.allCases)
    func maerSyncLeavesTheSharedItem(_ kind: Kind) {
        // The app's one session read the access of this case.
        defer { MaerSyncCarriers.session.reloadAccess() }
        enter(kind, "both", at: 1_000)
        signIn()
        #expect(held(kind) == "both" && shared(kind) == "both", "the sign-in took it from the other devices")
        enter(kind, "mine", at: 2_000)
        #expect(shared(kind) == "both", "with a service it still goes over iCloud")
        MaerSyncSignIn.signOut()
        #expect(held(kind) == "mine" && shared(kind) == "mine")
    }

    // MARK: The update

    /// The version before kept the headers in the iCloud keychain whatever
    /// the switch said.
    @Test("an update with iCloud off or with Mär Sync keeps the headers of every server, also when another device deletes them later",
          arguments: [false, true])
    func anUpdateWithICloudOffKeepsTheHeaders(withService: Bool) {
        defer { if withService { MaerSyncSignIn.signOut(); MaerSyncCarriers.session.reloadAccess() } }
        if withService { signIn() }
        AppStorageKeys.set(withService, for: AppStorageKeys.podcastICloudSync)
        // The version before noted nothing about the way.
        AppStorageKeys.set(nil as Data?, for: "iCloudAwayHeaders")
        otherDevice(.headers, writes: "gate", at: 1_000)
        #expect(held(.headers) == "gate", "the update shut every server behind a gate")
        otherDevice(.headers, writes: nil, at: nil)
        #expect(held(.headers) == "gate", "the headers hang on the shared item")
    }

    @Test("an update whose copy fails reads the shared headers on, and the next occasion makes the copy")
    func aFailedCopyLosesNothing() throws {
        let keychain = OwnKeychain()
        KeychainCalls.$own.withValue(keychain.calls) {
            otherDevice(.headers, writes: "gate", at: 1_000)
            AppStorageKeys.set(false, for: AppStorageKeys.podcastICloudSync)
            keychain.refuseWrites()
            #expect(held(.headers) == "gate", "no own item was taken for no headers")
            keychain.lock()
            #expect(onDevice { ServerHeaders.stored(for: Self.base) } == nil, "a locked keychain was taken for no headers")
            keychain.lock(false)
            #expect(held(.headers) == "gate")
            keychain.refuseWrites(errSecSuccess)
            #expect(held(.headers) == "gate")
            #expect(keychain.worlds(of: Kind.headers.account) == [false, true], "the copy was never made")
        }
    }

    /// Green before and after: the common update.
    @Test("an update with iCloud on changes no item", arguments: Kind.allCases)
    func anUpdateWithICloudOnChangesNothing(_ kind: Kind) {
        otherDevice(kind, writes: "both", at: nil)
        #expect(held(kind) == "both")
        SharedKeychain.followWay(by: "witness")
        #expect(held(kind) == "both" && shared(kind) == "both")
        #expect(item(kind.account, shared: false) == nil)
    }

    // MARK: The rule

    @Test("the newer moment stands, one unknown beats none, and a removal needs a moment to count")
    func theRule() {
        func item(_ value: String, _ at: Double?) -> SharedItemRule.Item { .init(value: value, at: at) }
        #expect(SharedItemRule.verdict(own: item("a", 2), shared: item("b", 1)) == .own)
        #expect(SharedItemRule.verdict(own: item("a", 1), shared: item("b", 2)) == .others)
        #expect(SharedItemRule.verdict(own: item("a", 1), shared: item("b", nil)) == .own)
        #expect(SharedItemRule.verdict(own: item("a", 0), shared: item("b", 1)) == .others)
        #expect(SharedItemRule.verdict(own: item("a", nil), shared: item("b", nil)) == .others)
        #expect(SharedItemRule.verdict(own: item("a", nil), shared: nil) == .own)
        #expect(SharedItemRule.verdict(own: item("a", 1), shared: nil, sharedRemovedAt: 2) == .removed)
        #expect(SharedItemRule.verdict(own: item("a", 3), shared: nil, sharedRemovedAt: 2) == .own)
        #expect(SharedItemRule.verdict(own: nil, ownRemovedAt: 2, shared: item("b", 1)) == .removed)
        #expect(SharedItemRule.verdict(own: nil, ownRemovedAt: 2, shared: item("b", nil)) == .removed)
        #expect(SharedItemRule.verdict(own: nil, ownRemovedAt: 2, shared: item("b", 3)) == .others)
        #expect(SharedItemRule.verdict(own: nil, shared: item("b", nil)) == .others)
        #expect(SharedItemRule.verdict(own: nil, ownRemovedAt: 2, shared: nil) == .nothing)
    }

    @Test("the way is open only with the switch and without a service")
    func theWay() {
        #expect(ICloudWay.isOpen(syncEnabled: true, serviceAccess: false))
        #expect(!ICloudWay.isOpen(syncEnabled: true, serviceAccess: true))
        #expect(!ICloudWay.isOpen(syncEnabled: false, serviceAccess: false))
        #expect(!ICloudWay.isOpen(syncEnabled: false, serviceAccess: true))
    }

    // MARK: The key-value store and CloudKit

    /// Counts the writes a carrier asks for, before the switch.
    private final class AskedStore: UserChoiceCloudStore {
        private let store: any UserChoiceCloudStore
        private(set) var writes = 0
        init(_ store: any UserChoiceCloudStore) { self.store = store }
        func dictionary(forKey key: String) -> [String: Any]? { store.dictionary(forKey: key) }
        func array(forKey key: String) -> [Any]? { store.array(forKey: key) }
        func set(_ value: Any?, forKey key: String) { store.set(value, forKey: key); writes += 1 }
        func synchronize() -> Bool { store.synchronize() }
        var dictionaryRepresentation: [String: Any] { store.dictionaryRepresentation }
        func removeObject(forKey key: String) { store.removeObject(forKey: key) }
    }

    @Test("the shared store takes and gives nothing while the way is closed, and a write that waited does not go out")
    func theStoreAsksTheSwitch() async {
        let far = InMemoryCloudStore()
        var isOpen = true
        let store = SwitchedCloudStore(far, isOpen: { isOpen })
        let near = AskedStore(store)
        let carrier = KeyValueStandCarrier(cloud: near, spacingSeconds: 0.2)
        carrier.write(upserts: ["a": [1, 1]], removing: [], by: "witness")
        carrier.write(upserts: ["b": [2, 2]], removing: [], by: "witness")
        #expect(far.dictionary(forKey: KeyValueStandCarrier.blobKey)?.keys.sorted() == ["a"], "the precondition: the second write waits")
        isOpen = false
        await eventually("the write that waited is over") { near.writes == 2 }
        #expect(far.dictionary(forKey: KeyValueStandCarrier.blobKey)?.keys.sorted() == ["a"], "a write went out after the switch")
        #expect(store.dictionary(forKey: KeyValueStandCarrier.blobKey) == nil && store.dictionaryRepresentation.isEmpty)
        store.removeObject(forKey: KeyValueStandCarrier.blobKey)
        isOpen = true
        #expect(store.dictionary(forKey: KeyValueStandCarrier.blobKey) != nil, "a removal went out while the way was closed")
        carrier.write(upserts: ["b": [2, 2]], removing: [], by: "witness")
        await eventually("the write after the switch landed") {
            far.dictionary(forKey: KeyValueStandCarrier.blobKey)?.keys.sorted() == ["a", "b"]
        }
    }

    @Test("a CloudKit zone takes and gives nothing while the way is closed; what waits goes out once it is open")
    func theZoneAsksTheSwitch() async throws {
        let far = CloudKitStandCarrierTests.FakeDatabase()
        var isOpen = true
        let zone = SwitchedZoneDatabase(far, isOpen: { isOpen })
        let carrier = CloudKitStandCarrier(database: zone, fallback: KeyValueStandCarrier(cloud: InMemoryCloudStore(), spacingSeconds: 0),
                                           defaults: AppStorageKeys.store)
        await carrier.refresh(by: "witness")
        isOpen = false
        carrier.write(upserts: ["a": [1, 1]], removing: [], by: "witness")
        await carrier.refresh(by: "witness")
        #expect(far.modifies.isEmpty, "a stand went out after the switch")
        // A page that was asked for before the switch.
        isOpen = true
        far.onPage = { isOpen = false }
        await #expect(throws: (any Error).self) { try await zone.changes(since: nil) }
        far.onPage = nil
        isOpen = true
        await carrier.refresh(by: "witness")
        #expect(far.modifies.flatMap(\.save).map(\.itemId) == ["a"], "what waited stayed behind")
    }

    @Test("switching off while this device plays takes its claim back once")
    func theClaimIsTakenBack() {
        AppStorageKeys.set(true, for: AppStorageKeys.podcastICloudSync)
        let far = InMemoryCloudStore()
        let carrier = KeyValueClaimCarrier(cloud: SwitchedCloudStore(far))
        let sync = PlaybackClaimSync(carrier: carrier, deviceId: { "dev-a" }, deviceName: { "iPhone" }, now: { 1_000 })
        func claim() -> PlaybackClaim? {
            far.dictionaryRepresentation[KeyValueClaimCarrier.key(for: "dev-a")].flatMap { PlaybackClaim.from(plist: $0) }
        }
        sync.claim(itemId: "rss:f:ep", position: 12)
        #expect(claim()?.released != true && claim() != nil, "the precondition: this device claims")
        AppStorageKeys.set(false, for: AppStorageKeys.podcastICloudSync)
        sync.withdrawAtSwitchOff()
        #expect(claim()?.released == true, "the other devices see this one play on")
        #expect(claim()?.position == nil && claim()?.duration == nil, "with the switch off the place went out once more")
    }

    @Test("switching off lets go of what another device said it plays: its title leaves the bar and no start goes to its place; switching on asks again",
          arguments: [false, true])
    func theClaimOfAnotherDeviceIsLetGo(playsHere: Bool) {
        AppStorageKeys.set(true, for: AppStorageKeys.podcastICloudSync)
        let carrier = ClaimCarrierTests.RecordingCarrier()
        let sync = PlaybackClaimSync(carrier: carrier, deviceId: { "dev-a" }, deviceName: { "iPhone" }, now: { 1_000_000 })
        if playsHere { sync.claim(itemId: "rss:f:here", position: 12) }
        carrier.held.append(PlaybackClaim(deviceId: "dev-b", itemId: "rss:f:there", t: 999_000, position: 700))
        sync.poll()
        #expect(sync.hint?.deviceId == "dev-b" && sync.current?.position == 700, "the precondition: the other device plays")
        AppStorageKeys.set(false, for: AppStorageKeys.podcastICloudSync)
        sync.withdrawAtSwitchOff()
        #expect(sync.hint == nil, "the bar still names what plays elsewhere")
        #expect(sync.current == nil, "a start would go to the place of the other device")
        sync.poll()
        #expect(sync.current == nil, "with the switch off a claim was taken")
        AppStorageKeys.set(true, for: AppStorageKeys.podcastICloudSync)
        sync.poll()
        #expect(sync.hint?.deviceId == "dev-b", "switched on again the other device is not seen")
    }
}
#endif
