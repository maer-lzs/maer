// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Security
import Testing
@testable import Maer

/// A sign-in the keychain did not take says so in the form of its source,
/// for gpodder, Subsonic, Jellyfin, Mär Sync and Pinchflat as for
/// Audiobookshelf: one sentence, with the keychain's code.
@MainActor
struct SignInNotStoredTests {
    private let english = "The sign-in could not be stored in the keychain."

    @Test("the one sentence, with the code, and Audiobookshelf says the same")
    func theOneSentence() {
        #expect(ErrorSentence.notStored(status: -25308)
                == ErrorSentence.with(String(localized: "The sign-in could not be stored in the keychain."), code: -25308))
        #expect(AuthViewModel.notStoredSentence(status: -25308) == ErrorSentence.notStored(status: -25308))
    }

    @Test("a failed write gives the sentence for its key; a write that holds, or deleting with an empty value, ends it")
    func theKeyGivesTheSentence() {
        let key = "sign-in-not-stored-\(UUID().uuidString)"
        defer { KeychainStore.delete(forKey: key) }
        KeychainStore.save("secret", forKey: key, adding: { _ in errSecInteractionNotAllowed })
        #expect(KeychainStore.notStoredSentence(forKeys: ["other", key]) == ErrorSentence.notStored(status: errSecInteractionNotAllowed))
        KeychainStore.save("secret", forKey: key)
        #expect(KeychainStore.notStoredSentence(forKeys: [key]) == nil, "a write that holds ends it")
        KeychainStore.save("secret", forKey: key, adding: { _ in errSecInteractionNotAllowed })
        KeychainStore.delete(forKey: key)
        #expect(KeychainStore.notStoredSentence(forKeys: [key]) == nil, "deleting ends it")
    }

    @Test("a Mär Sync sign-in whose token the keychain did not take reports it")
    func maerSyncReportsIt() {
        let kept = (AppStorageKeys.maerSyncURLValue, AppStorageKeys.maerSyncOwnerValue)
        defer {
            AppStorageKeys.maerSyncURLValue = kept.0
            AppStorageKeys.maerSyncOwnerValue = kept.1
            MaerSyncCarriers.session.reloadAccess()
        }
        let stored = MaerSyncSignIn.store(MaerSyncAccess(baseURL: URL(string: "https://sync.example.test")!, token: "t"),
                                          owner: "owner-a", keepToken: { _ in false })
        #expect(!stored, "the sign-in reported a token the keychain did not take")
    }

    @Test("the forms say the sentence after a save and when they open; the page of Mär Sync too", .needsTheSources)
    func theFormsSayIt() throws {
        for (file, setter) in [("Sources/Views/GPodderSettingsView.swift", "AppStorageKeys.setGpodderPassword(password)"),
                               ("Sources/Views/SubsonicSourceView.swift", "AppStorageKeys.setSubsonicPassword(password)"),
                               ("Sources/Views/JellyfinSourceView.swift", "AppStorageKeys.setJellyfinPassword(password)"),
                               ("Sources/Views/PodcastSourceView.swift", "PinchflatClient.setServer(url:")] {
            let text = try SourceTree.text(SourceTree.root.appendingPathComponent(file))
            #expect(text.contains("if !\(setter)") || text.contains("= \(setter)"), "\(file) discards its save")
            #expect(text.contains("KeychainStore.notStoredSentence(forKeys:"), "\(file) does not say the sentence")
        }
        let page = try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/Views/MaerSyncSettingsView.swift"))
        #expect(page.contains("if !MaerSyncSignIn.store(access, owner: account)"), "the page says Signed in for a token not kept")
    }

    @Test("no sign-in save discards its result, but the ones that delete", .needsTheSources)
    func noSaveIsDiscarded() throws {
        let setters = ["setGpodderPassword(", "setSubsonicPassword(", "setJellyfinPassword(", "setJellyfinToken(", "setMaerSyncToken("]
        var discarded: [String] = []
        for file in ProjectFileIntegrityTests.sourceFiles() {
            let lines = try SourceTree.text(file).components(separatedBy: "\n")
            for line in lines {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                guard let setter = setters.first(where: { trimmed.hasPrefix("AppStorageKeys.\($0)") }) else { continue }
                // Deleting with "" holds nothing that could fail to be stored.
                if trimmed.hasPrefix("AppStorageKeys.\(setter)\"\")") { continue }
                discarded.append("\(file.lastPathComponent): \(trimmed)")
            }
        }
        #expect(discarded.isEmpty, "a save of a sign-in discards its result: \(discarded)")
    }
}
#endif
