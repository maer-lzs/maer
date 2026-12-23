// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// What the Subsonic source keeps for one account and never shows another:
/// the libraries with what each feeds, and the kept song list.
@MainActor
@Suite(.serialized)
struct SubsonicAccountStockTests {
    private static let server = "https://sub-stock.example"

    /// The stored account, with two libraries assigned, put back afterwards.
    private func withAccount(_ body: () throws -> Void) throws {
        let url = AppStorageKeys.subsonicServerURLValue, user = AppStorageKeys.subsonicUsernameValue
        let known = AppStorageKeys.subsonicKnownLibraries, assignment = AppStorageKeys.subsonicAssignment
        defer {
            AppStorageKeys.subsonicServerURLValue = url
            AppStorageKeys.subsonicUsernameValue = user
            AppStorageKeys.subsonicKnownLibraries = known
            AppStorageKeys.subsonicAssignment = assignment
        }
        AppStorageKeys.subsonicServerURLValue = Self.server
        AppStorageKeys.subsonicUsernameValue = "anna"
        AppStorageKeys.subsonicKnownLibraries = [SourceLibrary(id: "1", name: "Music"), SourceLibrary(id: "2", name: "Books")]
        AppStorageKeys.subsonicAssignment = SourceLibraryAssignment(byLibrary: ["1": .music, "2": .audiobooks])
        try body()
    }

    @Test("another server or another user: the libraries and what they feed go with the account",
          arguments: [("https://sub-other.example", "anna"), ("https://sub-stock.example", "ben")])
    func aSwitchForgetsTheLibraries(address: String, user: String) throws {
        try withAccount {
            #expect(SubsonicProvider.forgetAccessOnSwitch(to: address, user: user), "the precondition: a switch")
            #expect(AppStorageKeys.subsonicKnownLibraries.isEmpty, "the next account sees the libraries of the one before")
            #expect(AppStorageKeys.subsonicAssignment.byLibrary.isEmpty, "requests to the next account name folders of the one before")
        }
    }

    @Test("the same account in another spelling keeps its libraries")
    func theSameAccountKeepsThem() throws {
        try withAccount {
            #expect(!SubsonicProvider.forgetAccessOnSwitch(to: Self.server + "/", user: "Anna"))
            #expect(AppStorageKeys.subsonicKnownLibraries.count == 2)
            #expect(AppStorageKeys.subsonicAssignment.byLibrary == ["1": .music, "2": .audiobooks])
        }
    }

    @Test("Fence: the page drops its own copy of the libraries on a switch, before it writes the assignment back", .needsTheSources)
    func thePageDropsItsCopy() throws {
        let page = try FetchAnswerTests.squeezedSource("Sources/Views/SubsonicSourceView.swift")
        let drop = try #require(page.range(of: "if MusicAccountSwitch.generation != account { libraries = [] assignment = SourceLibraryAssignment() }"),
                                "the page keeps the libraries of the account before")
        let write = try #require(page.range(of: "AppStorageKeys.subsonicModes = modes AppStorageKeys.subsonicAssignment = assignment"))
        #expect(drop.upperBound < write.lowerBound)
    }

    @Test("the kept song list belongs to one user of one server; the same user in other letters finds it")
    func theSongListIsOneUsers() throws {
        let anna = try #require(SubsonicClient(serverURL: Self.server, username: "anna", password: "p"))
        let ben = try #require(SubsonicClient(serverURL: Self.server, username: "ben", password: "p"))
        let again = try #require(SubsonicClient(serverURL: Self.server, username: "Anna", password: "q"))
        #expect(SubsonicProvider.songCatalogName(for: anna) != SubsonicProvider.songCatalogName(for: ben),
                "another user of the server reads the list of the one before")
        #expect(SubsonicProvider.songCatalogName(for: anna) == SubsonicProvider.songCatalogName(for: again))
    }
}
#endif
