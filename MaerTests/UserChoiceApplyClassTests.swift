// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// A round takes from the document only what travels. A statement under a
/// key of this device or of the machine, from a foreign or a later client,
/// never takes the device's own value, never becomes a stamp, and stays in
/// the document as it is.
@MainActor
@Suite(.serialized)
struct UserChoiceApplyClassTests {
    private func device(_ cloud: UserChoiceFakeCloud)
        -> (sync: UserChoiceCloudSync, defaults: UserDefaults, suite: String) {
        let suite = "apply-class-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        var clock = 100_000.0
        let sync = UserChoiceCloudSync(defaults: defaults, cloud: cloud, syncEnabled: { true },
                                       now: { clock += 1; return clock }, idFormSettled: { true })
        return (sync, defaults, suite)
    }

    private func blob(_ cloud: UserChoiceFakeCloud) -> [String: Any] {
        cloud.storage[UserChoiceCloudSync.blobKey] as? [String: Any] ?? [:]
    }

    @Test("the preconditions: the keys of the witness are of the classes they stand for")
    func theClassesOfTheWitness() {
        #expect(UserChoiceCatalog.statics["sleepTimerLastMinutes"] == .device)
        #expect(UserChoiceCatalog.statics["podcastIndexKey"] == .machine)
        #expect(UserChoiceCatalog.travelingScalars.contains("librarySortOption"))
    }

    /// Every decided family of elements, under the name it is stored by,
    /// with the prefix its statements travel under. `radioRecentTimes` rides
    /// with the stations' statements.
    static let familyOfStore: [String: String] = [
        "radioFavorites": UserChoiceCatalog.favoritePrefix,
        "recentSearches": UserChoiceCatalog.searchPrefix,
        "continueHiddenMarkers": UserChoiceCatalog.hiddenPrefix,
        "radioRecents": UserChoiceCatalog.recentStationPrefix,
        "radioRecentTimes": UserChoiceCatalog.recentStationPrefix,
        "playlistPlays": UserChoiceCatalog.playlistPlayPrefix,
        "premiumMarkedFeeds": UserChoiceCatalog.premiumMarkPrefix,
        "blockedFeedKeys": UserChoiceCatalog.feedBlockPrefix,
        "coListenedHidden": UserChoiceCatalog.hiddenShowPrefix,
        "knownServers": UserChoiceCatalog.knownServerPrefix,
        "podcastSubscriptions": UserChoiceCatalog.subscriptionPrefix,
        "radioManualStations": UserChoiceCatalog.manualStationPrefix,
        "radioVariantSelection": UserChoiceCatalog.variantPrefix,
    ]

    @Test("every family of the catalogue travels, and every decided family has its prefix")
    func everyFamilyTravels() {
        for family in UserChoiceCatalog.familyPrefixes {
            #expect(UserChoiceCatalog.travels(cloudKey: family + "k"), "the family \(family) does not travel")
        }
        for (store, family) in Self.familyOfStore {
            #expect(UserChoiceCatalog.statics[store] == .travels, "\(store) is not a decided family that travels")
            #expect(UserChoiceCatalog.travels(cloudKey: family + "k"), "\(store) is decided, its prefix \(family) does not travel")
        }
        #expect(Set(Self.familyOfStore.values) == Set(UserChoiceCatalog.familyPrefixes),
                "a family of the catalogue without its decided store, or the other way round")
    }

    @Test("a chosen variant of a station in the document is taken after a round")
    func aVariantIsTaken() {
        let cloud = UserChoiceFakeCloud()
        let b = device(cloud)
        defer { UserDefaults().removePersistentDomain(forName: b.suite) }
        let key = "radio:rb:v"
        let entry = UserChoiceEntry(value: .string("https://stream.example/hq"), t: 50_000)
        cloud.storage[UserChoiceCloudSync.blobKey] = [UserChoiceCatalog.variantPrefix + key: entry.plist]
        b.sync.reconcile()
        #expect(RadioStore.allVariantSelections(defaults: b.defaults)[key] == "https://stream.example/hq",
                "the chosen variant was not taken")
        #expect(b.sync.localStamps()?[UserChoiceCatalog.variantPrefix + key] == 50_000)
    }

    @Test("a statement of a device key and of a machine key stays out of the settings and in the document; one that travels is taken")
    func onlyWhatTravelsIsTaken() {
        let cloud = UserChoiceFakeCloud()
        let b = device(cloud)
        defer { UserDefaults().removePersistentDomain(forName: b.suite) }
        b.defaults.set(15.0, forKey: "sleepTimerLastMinutes")
        b.defaults.set("own", forKey: "podcastIndexKey")
        let deviceEntry = UserChoiceEntry(value: .double(90), t: 50_000)
        let machineEntry = UserChoiceEntry(value: .string("foreign"), t: 50_000)
        cloud.storage[UserChoiceCloudSync.blobKey] = [
            "sleepTimerLastMinutes": deviceEntry.plist,
            "podcastIndexKey": machineEntry.plist,
            "librarySortOption": UserChoiceEntry(value: .string("title"), t: 50_000).plist,
        ]
        for round in 1...2 {
            b.sync.reconcile()
            #expect(b.defaults.double(forKey: "sleepTimerLastMinutes") == 15, "round \(round): the device key took the document's value")
            #expect(b.defaults.string(forKey: "podcastIndexKey") == "own", "round \(round): the machine key took the document's value")
            #expect(UserChoiceEntry.from(plist: blob(cloud)["sleepTimerLastMinutes"]) == deviceEntry, "round \(round): the document lost the device statement")
            #expect(UserChoiceEntry.from(plist: blob(cloud)["podcastIndexKey"]) == machineEntry, "round \(round): the document lost the machine statement")
        }
        #expect(b.defaults.string(forKey: "librarySortOption") == "title", "the statement that travels was not taken")
    }

    @Test("a statement of a device key is never stamped: a later choice on this device is not judged against it")
    func aSkippedStatementLeavesNoStamp() {
        let cloud = UserChoiceFakeCloud()
        let b = device(cloud)
        defer { UserDefaults().removePersistentDomain(forName: b.suite) }
        cloud.storage[UserChoiceCloudSync.blobKey] = [
            "sleepTimerLastMinutes": UserChoiceEntry(value: .double(90), t: 50_000).plist,
        ]
        b.sync.reconcile()
        #expect(b.defaults.object(forKey: "sleepTimerLastMinutes") == nil, "the device key was written from the document")
        let stamps = b.sync.localStamps()
        #expect(stamps != nil, "the precondition: the stamps were read")
        #expect(stamps?["sleepTimerLastMinutes"] == nil, "the skipped statement became a stamp")
    }

    /// A key a later build makes travel: this build passes it over without
    /// a stamp, so the build after the update takes it.
    @Test("a key passed over as unknown is taken after an update that knows it")
    func anUnknownKeyIsTakenAfterTheUpdate() {
        let cloud = UserChoiceFakeCloud()
        let suite = "apply-class-update-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        var clock = 100_000.0
        let key = "laterFamily.L"
        let entry = UserChoiceEntry(value: .double(7000), t: 7000)
        cloud.storage[UserChoiceCloudSync.blobKey] = [key: entry.plist]

        let before = UserChoiceCloudSync(defaults: defaults, cloud: cloud, syncEnabled: { true },
                                         now: { clock += 1; return clock }, idFormSettled: { true })
        before.reconcile()
        #expect(defaults.object(forKey: key) == nil, "the build that does not know the key took it")
        #expect(before.localStamps()?[key] == nil, "the passed over key became a stamp")
        #expect(UserChoiceEntry.from(plist: blob(cloud)[key]) == entry, "the document lost the statement")

        let after = UserChoiceCloudSync(defaults: defaults, cloud: cloud, syncEnabled: { true },
                                        now: { clock += 1; return clock }, idFormSettled: { true },
                                        alsoTravels: { $0.hasPrefix("laterFamily.") })
        after.reconcile()
        #expect(defaults.object(forKey: key) as? Double == 7000, "the build that knows the key did not take it")
        #expect(after.localStamps()?[key] == 7000)
    }
}
#endif
