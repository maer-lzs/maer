// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// What the runners of the sync are built with, and what never leaves
    /// this device.
    @Suite struct SyncWiringFenceTests {
        /// The files that read the id of the process to tell own from
        /// foreign, and the store itself; nothing else may.
        static let comparers: Set = ["PlayerCoordinator.swift", "PlayerViewModel.swift", "PlayingNow.swift",
                                     "PlaybackClaimSync.swift", "ListeningStats.swift", "SyncHistoryStore.swift"]

        @Test("the id of the process is read only where own is told from foreign; whatever lasts takes the lasting id")
        func everyLastingWriterTakesTheLastingId() throws {
            let files = try Tree.shared.sources()
            #expect(files.contains { $0.code.contains("SyncHistoryStore.entryDeviceId") }, "no lasting writer was found")
            Fence.eachFile(files, offenders: [
                TreeFile(path: "Sources/Networking/SyncQueue.swift", text: "deviceId: SyncHistoryStore.deviceId, startedAt: started"),
            ]) { file in
                !Self.comparers.contains(file.name) && file.code.contains(#/SyncHistoryStore\.deviceId(?![A-Za-z0-9_])/#)
                    ? ["takes the id of the process"] : []
            }
        }

        static let carriers = "Sources/Networking/MaerSyncCarriers.swift"

        @Test("the session of the app is built with the lasting id")
        func theSessionTakesTheLastingId() throws {
            let file = try Tree.shared.file(Self.carriers)
            Fence.eachFile([file], offenders: [
                file.replacing("deviceId: { SyncHistoryStore.lastingDeviceId }", with: "deviceId: { SyncHistoryStore.entryDeviceId }"),
            ]) { file in
                let built = file.squeezed.components(separatedBy: "static let session = MaerSyncSession(").dropFirst()
                guard built.count == 1, let call = built.first else { return ["the session is built \(built.count) times"] }
                return call.prefix(700).contains("deviceId: { SyncHistoryStore.lastingDeviceId }") ? [] : ["the session takes another id"]
            }
        }

        static let codeDoor = "Sources/Networking/DeviceLinkCodeStore.swift"

        @Test("the device code lies behind one door that reads and deletes, and never names the iCloud keychain")
        func theDeviceCodeNeverTravels() throws {
            let files = try Tree.shared.sources()
            let door = try files.at(Self.codeDoor)
            try Fence.wholeSet(files, offenders: [
                door.appending("\nKeychainStore.save(code, forKey: keychainKey)"),
                door.appending("\nKeychainStore.delete(forKey: keychainKey, synchronizable: true)"),
                TreeFile(path: "Sources/X.swift", text: "KeychainStore.load(forKey: \"deviceLinkCode\")"),
                TreeFile(path: "Sources/X.swift", text: "KeychainStore.save(code, forKey: DeviceLinkCodeStore.keychainKey)"),
            ]) { files in
                var findings: [String] = []
                let door = try files.at(Self.codeDoor).code
                if door.contains("synchronizable") { findings.append("the door names the way through the iCloud keychain") }
                if door.contains("KeychainStore.save(") { findings.append("the door writes a code") }
                for file in files where file.path != Self.codeDoor {
                    if file.code.contains("deviceLinkCode") || file.code.contains("DeviceLinkCodeStore.keychainKey") {
                        findings.append("\(file.path) names the code past the door")
                    }
                }
                return findings
            }
        }

        /// The arguments of the call that begins at `opening`, up to its
        /// own closing bracket.
        static func arguments(of opening: String, in text: String) -> String? {
            guard let start = text.range(of: opening) else { return nil }
            var depth = 1
            var out = ""
            for character in text[start.upperBound...] {
                if character == "(" { depth += 1 }
                if character == ")" { depth -= 1 }
                if depth == 0 { return out }
                out.append(character)
            }
            return nil
        }

        /// The enrolled types whose initializer takes a shelf, with the
        /// arguments the app builds them with.
        static func shelved(_ files: [TreeFile]) -> [(type: String, arguments: String)] {
            let takers = files.filter { $0.code.contains("shelf: RestingShelf? = nil") }
            return files.flatMap { file in
                file.squeezed.components(separatedBy: "AccessFollowers.enrolled(").dropFirst().compactMap { rest in
                    // The door that takes the enrolling as an argument; its defaults are held below.
                    if rest.hasPrefix("$0)") { return file.path == "Sources/ViewModels/PlayerCoordinator.swift" ? nil : (file.name, "an enrolling handed in") }
                    let type = String(rest.prefix { $0.isLetter || $0.isNumber })
                    guard takers.contains(where: { $0.code.contains("class \(type)") }),
                          let arguments = Self.arguments(of: "\(type)(", in: rest) else { return nil }
                    return (type, arguments)
                }
            }
        }

        @Test("every runner of the app that can lay an account's rest on the shelf is given the shelf")
        func everyShelvedRunnerGetsTheShelf() throws {
            let files = try Tree.shared.sources()
            #expect(Self.shelved(files).count == 4, "\(Self.shelved(files).map(\.type))")
            let feedAuth = try files.at("Sources/Networking/FeedAuthSync.swift")
            Fence.wholeSet(files, offenders: [
                feedAuth.replacing("shelf: MaerDatabase.restingShelf", with: "shelf: nil"),
                feedAuth.replacing("identity: { AccessFollowers.identity }, ", with: ""),
                TreeFile(path: "Sources/X.swift", text: "static func made(enroll: (Notices) -> Notices = { AccessFollowers.enrolled($0) }) -> Notices {"),
            ]) { files in
                Self.shelved(files).compactMap { type, arguments in
                    let held = arguments.contains("shelf: MaerDatabase.restingShelf") && arguments.contains("identity: {")
                    return held ? nil : "\(type) is built with \(arguments)"
                }
            }
        }

        /// The coordinator builds the channel of the notices in a function of
        /// its own, whose defaults are the app's.
        @Test("the channel of the notices takes the shelf and the account, and is enrolled")
        func theNoticesGetTheShelf() throws {
            let coordinator = try Tree.shared.file("Sources/ViewModels/PlayerCoordinator.swift")
            let parts = [
                "shelf: RestingShelf? = MaerDatabase.restingShelf,",
                "identity: @escaping () -> String? = { AccessFollowers.identity },",
                "enroll: (PlaybackNotices) -> PlaybackNotices = { AccessFollowers.enrolled($0) }) -> PlaybackNotices {",
                "let own = enroll(PlaybackNotices(ablage: ablage, shelf: shelf, identity: identity))",
            ]
            Fence.eachFile([coordinator], offenders: parts.map { coordinator.replacingSqueezed($0, with: "") }) { file in
                parts.filter { !file.squeezed.contains($0) }.map { "the channel is built without: \($0)" }
            }
        }

        @Test("the recorded envelopes are read, never sealed anew by the test that opens them")
        func theEnvelopeFileIsARecord() throws {
            let file = try Tree.shared.file("MaerTests/FeedAuthEnvelopeFixtureTests.swift")
            Fence.eachFile([file], offenders: [file.appending("\nlet fresh = FeedAuthCrypto.seal(plain, code: code)")]) { file in
                file.code.contains("FeedAuthCrypto.seal(") ? ["seals; the file would then measure itself"] : []
            }
        }
    }
}
