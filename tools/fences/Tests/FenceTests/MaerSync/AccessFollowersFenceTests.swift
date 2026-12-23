// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// A sign-in and a sign-out reach every runner: whoever follows the
    /// access enrolls, only one file writes the access, and the rule that a
    /// carrier must change is asked in one place.
    @Suite struct AccessFollowersFenceTests {
        static let runners = ["PodcastCloudSync", "PlaybackClaimSync", "ListeningStatsStore", "MaerPlaylistCloudSync",
                              "UserChoiceCloudSync", "FeedAuthSync"]
        static let signIn = "Sources/Networking/MaerSyncSignIn.swift"

        /// The types a file makes a follower of the access.
        static func followers(in file: TreeFile) -> [String] {
            file.codeLines.compactMap { line in
                guard line.hasPrefix("extension "), line.contains(": AccessFollower {") else { return nil }
                return line.dropFirst("extension ".count).split(separator: ":").first.map(String.init)
            }
        }

        /// Whether a file enrolls the type where it builds it, itself or
        /// through the door it takes with the app's own as the default.
        static func enrolls(_ name: String, in file: TreeFile) -> Bool {
            file.code.contains("AccessFollowers.enrolled(\(name)(")
                || (file.code.contains("= enroll(\(name)(") && file.code.contains("-> \(name) = { AccessFollowers.enrolled($0) }"))
        }

        @Test("every runner follows the access, and whoever follows it enrolls where it is built")
        func whoFollowsEnrolls() throws {
            let files = try Tree.shared.sources()
            let claim = try files.at("Sources/Networking/PlaybackClaimSync.swift")
            try Fence.wholeSet(files, offenders: [
                claim.replacing("AccessFollowers.enrolled(PlaybackClaimSync())", with: "PlaybackClaimSync()"),
                claim.replacing("extension PlaybackClaimSync: AccessFollower {", with: "extension PlaybackClaimSync {"),
                TreeFile(path: "Sources/X.swift", text: "extension SeventhRunner: AccessFollower {\n}"),
                files.at("Sources/ViewModels/PlayerCoordinator.swift").replacing("{ AccessFollowers.enrolled($0) }", with: "{ $0 }"),
            ]) { files in
                let followers = files.flatMap { Self.followers(in: $0) }
                let missing = Self.runners.filter { !followers.contains($0) }.map { "\($0) does not follow the access" }
                let loose = followers.filter { name in !files.contains { Self.enrolls(name, in: $0) } }
                return missing + loose.map { "\($0) follows and does not enroll" }
            }
        }

        /// The lines that name the token or the address of the access by a
        /// writer or by the key. The one line that only asks for the
        /// sentence of a failed write reads and is no writer.
        static func namingLines(in file: TreeFile) -> (writers: Int, readers: Int) {
            let naming = ["AppStorageKeys.setMaerSyncToken(", "AppStorageKeys.maerSyncURLValue =", "KeychainKey.maerSyncToken",
                          "AppStorageKeys.maerSyncURL)", "AppStorageKeys.maerSyncURL,"]
            let named = file.codeLines.filter { line in naming.contains { line.contains($0) } }
            let readers = named.filter { $0.contains("notStoredSentence(forKeys:") }.count
            return (named.count - readers, readers)
        }

        @Test("only signing in and signing out write the access, and both move the runners")
        func onlyTheSignInWritesTheAccess() throws {
            // The keys' own home defines the writers.
            let files = try Tree.shared.sources().filter { $0.name != "AppStorageKeys.swift" }
            let signIn = try files.at(Self.signIn)
            try Fence.wholeSet(files, offenders: [
                TreeFile(path: "Sources/X.swift", text: "AppStorageKeys.setMaerSyncToken(token)"),
                TreeFile(path: "Sources/X.swift", text: "KeychainStore.save(token, forKey: KeychainKey.maerSyncToken)"),
                signIn.replacing("AccessFollowers.followAll(by: \"sign-out\")", with: ""),
            ]) { files in
                var findings: [String] = []
                for file in files {
                    let (writers, readers) = Self.namingLines(in: file)
                    let expected = file.path == Self.signIn ? (4, 1) : (0, 0)
                    if (writers, readers) != expected { findings.append("\(file.path): \(writers) writers and \(readers) readers of the access") }
                }
                let moves = try files.at(Self.signIn).code.components(separatedBy: "AccessFollowers.followAll(by:").count - 1
                if moves != 2 { findings.append("the sign-in and the sign-out move the runners \(moves) times") }
                return findings
            }
        }

        @Test("the rule that a carrier must change is asked in the one change alone, and the five runners change through it")
        func theRuleIsAskedOnce() throws {
            let files = try Tree.shared.sources()
            let home = "Sources/Networking/CarrierFollow.swift"
            try Fence.wholeSet(files, offenders: [
                TreeFile(path: "Sources/X.swift", text: "if CarrierWay.mustChange(holdsService: h, signedIn: s) {"),
                TreeFile(path: "Sources/Networking/PodcastCloudSync.swift", text: "carrier = next()"),
            ]) { files in
                var findings: [String] = []
                for file in files {
                    let asks = file.codeLines
                        .filter { $0.contains("mustChange(") && !$0.contains("func mustChange(") }.count
                    if asks != (file.path == home ? 1 : 0) { findings.append("\(file.path) asks the rule \(asks) times") }
                }
                let changing = Set(files.filter { $0.code.contains("CarrierFollow.change(") }.map(\.name))
                let five: Set = ["ListeningStats.swift", "MaerPlaylistCloudSync.swift", "PlaybackClaimSync.swift",
                                 "PodcastCloudSync.swift", "UserChoiceCloudSync.swift"]
                return findings + changing.symmetricDifference(five).sorted().map { "\($0): not one of the five that change through the one place" }
            }
        }
    }
}
