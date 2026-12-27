// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// Sums, cuts and calls that stand in one place of the sources: every
    /// other caller asks that place. What the places answer is held by the
    /// cases of the app.
    @Suite struct OnePlaceFenceTests {
        struct Place: Sendable, CustomTestStringConvertible {
            let what: String
            /// The forms a second place would have, counted together, with
            /// every run of whitespace as one space, so one may cross lines.
            let forms: [String]
            /// How often each file has one of them.
            let stock: [String: Int]
            var testDescription: String { what }
        }

        // STOCK WITHOUT SINGLE REASONS: each count is how often the one place
        // spells its form; why there is one place, `what` and the comment
        // above an entry say.
        static let places: [Place] = [
            Place(what: "the columns of a cover grid", forms: ["(minColumnWidth + gridSpacing)", "(Self.minColumnWidth + Self.gridSpacing)"],
                  stock: ["BookGridComponents.swift": 1]),
            Place(what: "the cut of the suggestions", forms: ["prefix(suggestionLimit)", "prefix(BookQuery.suggestionLimit)"],
                  stock: ["AppShortcuts.swift": 1]),
            Place(what: "the way of a command to the front", forms: ["continueInForeground("], stock: ["WidgetShared.swift": 1]),
            Place(what: "a command that opens the app without a question first", forms: ["continueInForeground(nil, alwaysConfirm: false)"],
                  stock: ["WidgetShared.swift": 1]),
            // The reading of the rows for Siri's play and for the index; every
            // query of the audio domain asks the book query instead.
            Place(what: "the reading of the books", forms: ["BookQuery.current()"], stock: ["AppShortcuts.swift": 2]),
            // Three times in the rule itself; the page asks once.
            Place(what: "the comparison of the conflicting feeds", forms: ["conflictingFeeds(local: "],
                  stock: ["GPodderConflictResolution.swift": 3, "GPodderConflictResolutionView.swift": 1]),
            // Both handshakes of Mär Sync begin at the tunnel's meeting, and
            // each protocol is spelled once.
            Place(what: "the classic handshake", forms: ["NoiseHandshake("], stock: ["MaerSyncTunnel.swift": 1]),
            Place(what: "the hybrid handshake", forms: ["NoiseHybridInitiator("], stock: ["MaerSyncTunnel.swift": 1]),
            Place(what: "the name of the classic protocol", forms: ["\"Noise_NK_25519_ChaChaPoly_SHA256\""], stock: ["NoiseNK.swift": 1]),
            Place(what: "the name of the hybrid protocol", forms: ["\"Noise_NKhfs_25519+MLKEM768_ChaChaPoly_SHA256\""],
                  stock: ["NoiseHybrid.swift": 1]),
            // The app's register is one shared object no case may switch.
            Place(what: "the end of the player at a change of account", forms: ["playerCoordinator.endForAnotherAccount()"],
                  stock: ["AccessFollowers.swift": 1]),
            Place(what: "the last word of the player before that end", forms: ["viewModel?.holdForAccountSwitch()"],
                  stock: ["PlayerCoordinator.swift": 1]),
            Place(what: "the hand-over a start makes up for, before anything plays or syncs", forms: ["AccessFollowers.makeUpAtStart()"],
                  stock: ["MaerApp.swift": 1]),
            Place(what: "that start judges by what the session knows", forms: ["makesUpAtStart(known: MaerSyncCarriers.session.knowsItsAccount)"],
                  stock: ["AccessFollowers.swift": 1]),
            // The scene coming back asks the runners in one function, whose
            // order the cases of the app hold.
            Place(what: "the runners asked when the scene comes back", forms: ["refreshCarriersOnReturn("],
                  stock: ["AppHousekeeping.swift": 2]),
            Place(what: "the return of the scene asks the app's own runners, with nothing handed in", forms: ["refreshCarriersOnReturn()"],
                  stock: ["AppHousekeeping.swift": 1]),
            Place(what: "the return of the scene asks at the app's session by default",
                  forms: ["static func refreshCarriersOnReturn(session: MaerSyncSession = MaerSyncCarriers.session,"],
                  stock: ["AppHousekeeping.swift": 1]),
            // Only the button of the source page mirrors, no session start
            // and no tab.
            Place(what: "the mirror of the subscriptions onto Audiobookshelf", forms: ["PodcastSubscriptionSync.reconcile("],
                  stock: ["PodcastSourceView.swift": 1]),
            Place(what: "the button of the mirror sends the covers of the shows that are there already",
                  forms: ["PodcastSubscriptionSync.reconcile(refreshExistingCovers: true)"], stock: ["PodcastSourceView.swift": 1]),
            Place(what: "the count of the shows a refresh missed", forms: ["lastRefreshMissed = fetched.failures"],
                  stock: ["ABSPodcastProvider.swift": 1]),
            // The round of gpodder and the push of one playback ask on the
            // app's own shelf, each at its head: the round before its gate
            // opens, the push quietly, since the player asks on every tick.
            Place(what: "the question whose subscriptions gpodder would run for",
                  forms: ["guard Self.followsTheSubscriptions(on: MaerDatabase.restingShelf"], stock: ["GPodderSync.swift": 2]),
            Place(what: "the round of gpodder asks whose subscriptions these are before its gate", forms: [
                "guard AppStorageKeys.gpodderEnabledValue, let config else { return report } "
                    + "guard Self.followsTheSubscriptions(on: MaerDatabase.restingShelf) else { return report } guard roundGate.begin() else {",
            ], stock: ["GPodderSync.swift": 1]),
            Place(what: "the push of a playback asks whose subscriptions these are first, and quietly", forms: [
                "func notePlayback(itemId: String, position: Double, duration: Double, epoch: Int? = nil) { "
                    + "guard AppStorageKeys.gpodderEnabledValue, config != nil else { return } "
                    + "guard Self.followsTheSubscriptions(on: MaerDatabase.restingShelf, quietly: true) else { return }",
            ], stock: ["GPodderSync.swift": 1]),
            // The pull hands every result to the page, the failed ones too:
            // without them the token would move past a record that never came.
            Place(what: "a pull keeps the records that failed", forms: [
                "let fetched = result.modificationResultsByID.values.map { modification in modification.map { change in change.record } }",
            ], stock: ["CloudZoneDatabase.swift": 1]),
            Place(what: "the answer of a pull is the page that throws over a failed record",
                  forms: ["return try Self.page(records: fetched, deleted: result.deletions.map(\\.recordID.recordName),"],
                  stock: ["CloudZoneDatabase.swift": 1]),
            // The page of Mär Sync says why the keychain did not take a key,
            // at each of the three ways it can happen.
            Place(what: "an accepted key the keychain refuses is said, and the question stays", forms: [
                "guard MaerSyncSignIn.acceptKey(change.offered, forAddress: serverURL) else { "
                    + "let status = MaerSyncSignIn.keyNotStoredStatus(forAddress: serverURL) "
                    + "setStatus(ErrorSentence.keyNotStored(status: status.map(Int.init)), isError: true) return }",
            ], stock: ["MaerSyncSettingsView.swift": 1]),
            Place(what: "the line of a key the rounds could not store", forms: [
                "case .keyNotStored(let status): HintLine(systemImage: \"key\") { Text(ErrorSentence.keyNotStored(status: status)) }",
            ], stock: ["MaerSyncSettingsView.swift": 1]),
            Place(what: "a sign-in whose key the keychain refuses is said, and the held key is read again", forms: [
                "case .keyPinNotStored(let status): heldKey = MaerSyncSignIn.heldKeyRead(forAddress: serverURL) "
                    + "setStatus(ErrorSentence.keyNotStoredAtSignIn(status: status.map(Int.init)), isError: true)",
            ], stock: ["MaerSyncSettingsView.swift": 1]),
            // The id lies in the keychain: named once for its holder, once
            // where the old copy leaves the settings.
            Place(what: "the name of the device id", forms: ["\"syncHistoryDeviceId\""], stock: ["SyncHistoryStore.swift": 2]),
            Place(what: "the holder of the device id", forms: ["DeviceIdHolder(account: \"syncHistoryDeviceId\")"],
                  stock: ["SyncHistoryStore.swift": 1]),
            Place(what: "the holder of the device id reads the keychain by default",
                  forms: ["reading: @escaping @Sendable (String) -> KeychainRead = { KeychainStore.read(forKey: $0) },"],
                  stock: ["SyncHistoryStore.swift": 1]),
            Place(what: "the old copy of the device id leaving the settings", forms: ["AppStorageKeys.remove(\"syncHistoryDeviceId\")"],
                  stock: ["SyncHistoryStore.swift": 1]),
            Place(what: "the counts of a run on the page of the history", forms: ["Text(Self.summary(entry.counters))"],
                  stock: ["SyncHistoryView.swift": 1]),
            // The ways that end without a visible sign say themselves in the
            // log; the counts of the choices are read there by a case.
            Place(what: "the line of an offered feed already being fetched", forms: ["\"SUBSCRIBE cloud adoption skipped, already fetching"],
                  stock: ["PodcastSubscriptions.swift": 1]),
            Place(what: "the counts of a show's refresh and of its full history",
                  forms: ["\"PODCAST refresh show=", "\"PODCAST full history\\(browsed ? \" browsed\" : \"\", privacy: .public) show="],
                  stock: ["PodcastSubscriptions.swift": 2]),
            Place(what: "the line of a round of feed sign-ins that holds back", forms: ["\"FEEDAUTH unchanged, nothing put up envelope="],
                  stock: ["FeedAuthSync.swift": 1]),
            Place(what: "the line of a mirror that kept shows home or held them back", forms: ["\"SUBSYNC create held keptHome="],
                  stock: ["PodcastSubscriptionSync.swift": 1]),
        ]

        @Test("a sum, a cut or a call stands in its one place", arguments: places)
        func onePlace(_ place: Place) throws {
            let offenders = place.forms.map { TreeFile(path: "Sources/Views/X.swift", text: "let a = \($0)next") }
            Fence.wholeSet(try Tree.shared.shipped(), offenders: offenders) { files in
                var counts: [String: Int] = [:]
                for file in files {
                    let count = place.forms.reduce(0) { $0 + file.squeezed.components(separatedBy: $1).count - 1 }
                    if count > 0 { counts[file.name, default: 0] += count }
                }
                return StockDrift.findings(counts: counts, stock: place.stock)
            }
        }

        /// The lines of a file that hold an attribute alone, with the doc
        /// comment of the declaration below it.
        static func attributesAboveComments(in file: TreeFile) -> [String] {
            let lines = file.lines.map { $0.trimmingCharacters(in: .whitespaces) }
            return lines.indices.dropLast().filter { index in
                lines[index + 1].hasPrefix("///")
                    && lines[index].range(of: #"^@[A-Za-z]+(\(.*\))?$"#, options: .regularExpression) != nil
            }.map { "line \($0 + 1): an attribute stands above the doc comment" }
        }

        @Test("no attribute stands above the doc comment of what it marks")
        func theAttributeBelowTheComment() throws {
            let offenders = ["@MainActor\n/// Says.\nfunc a() {}", "    @available(iOS 26.0, *)\n    /// Says.\n    func a() {}"]
            Fence.eachFile(try Tree.shared.shipped(), offenders: offenders.map { TreeFile(path: "Sources/X.swift", text: $0) }) {
                Self.attributesAboveComments(in: $0)
            }
        }
    }
}
