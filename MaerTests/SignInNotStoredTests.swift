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

    /// What a notification observer saw. Unchecked because the post comes
    /// synchronously on the thread of the test, which alone reads it after.
    private final class Seen: @unchecked Sendable { var arrived = false }

    @Test("a Mär Sync sign-in whose token the keychain did not take reports it, keeps the former sign-in and lets nothing follow")
    func maerSyncKeepsTheFormerSignIn() {
        let kept = (AppStorageKeys.maerSyncURLValue, AppStorageKeys.maerSyncOwnerValue)
        let servers = UserDefaults.standard.data(forKey: KnownServers.storeKey)
        let base = URL(string: "https://sync-\(UUID().uuidString.prefix(8).lowercased()).example.test")!
        let seen = Seen()
        let observer = NotificationCenter.default.addObserver(forName: FeedAdoptionPending.accessArrived,
                                                              object: nil, queue: nil) { _ in seen.arrived = true }
        defer {
            NotificationCenter.default.removeObserver(observer)
            AppStorageKeys.maerSyncURLValue = kept.0
            AppStorageKeys.maerSyncOwnerValue = kept.1
            MaerSyncSignedOutMark.lift(base)
            UserDefaults.standard.set(servers, forKey: KnownServers.storeKey)
            // The one item of the access a sign-in here wrote goes too.
            AppStorageKeys.setMaerSyncAccess(nil)
            MaerSyncCarriers.session.reloadAccess()
        }
        AppStorageKeys.maerSyncURLValue = "https://former.example.test"
        AppStorageKeys.maerSyncOwnerValue = "owner-former"
        MaerSyncSignedOutMark.set(base)
        let stored = MaerSyncSignIn.store(MaerSyncAccess(baseURL: base, token: "t"),
                                          owner: "owner-a", keepToken: { _ in false })
        #expect(!stored, "the sign-in reported a token the keychain did not take")
        #expect(AppStorageKeys.maerSyncURLValue == "https://former.example.test", "the address moved without a token")
        #expect(AppStorageKeys.maerSyncOwnerValue == "owner-former", "the account moved without a token")
        #expect(MaerSyncSignedOutMark.isSet(base), "the sign-out mark was lifted without a token")
        #expect(!seen.arrived, "the feeds were told an access arrived")
        #expect(!KnownServers.suggestions(for: .maerSync).contains { $0.url == base.absoluteString },
                "the address was remembered without a token")
    }

    @Test("a sign-in to Mär Sync writes the token first and lets the rest follow only when it holds", .needsTheSources)
    func theTokenComesFirst() throws {
        let text = try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/Networking/MaerSyncSignIn.swift"))
        let start = try #require(text.range(of: "static func store(_ access: MaerSyncAccess"))
        let end = try #require(text[start.upperBound...].range(of: "\n    }\n"))
        let body = text[start.upperBound..<end.lowerBound]
        let keep = try #require(body.range(of: "= keepToken("), "store does not write the token")
        let guarded = try #require(body.range(of: "guard kept else"), "store goes on without the token")
        #expect(keep.lowerBound < guarded.lowerBound)
        for step in ["maerSyncURLValue =", "maerSyncOwnerValue =", "MaerSyncSignedOutMark.lift(", "reloadAccess()",
                     "PodcastFeedAuth.rewriteAll(", "AccessFollowers.followAll(", "rememberAddress(", "accessArrived"] {
            let at = try #require(body.range(of: step), "store lost \(step)")
            #expect(guarded.upperBound <= at.lowerBound, "\(step) runs before the token holds")
        }
    }

    /// The keychain refuses: the item of the secret is gone first, so the
    /// write is an add, and the add says no.
    private static let refuse: (String) -> Bool = {
        KeychainStore.save($0, forKey: KeychainKey.podcastIndexSecret, adding: { _ in errSecInteractionNotAllowed })
    }

    /// Runs `body` with no PodcastIndex secret in the keychain and none in
    /// the settings, and puts back what stood.
    private func withoutThePodcastIndexSecret(_ body: () -> Void) {
        let keychain = KeychainStore.load(forKey: KeychainKey.podcastIndexSecret)?.reveal()
        let defaults = UserDefaults.standard.string(forKey: AppStorageKeys.podcastIndexSecret)
        KeychainStore.delete(forKey: KeychainKey.podcastIndexSecret)
        UserDefaults.standard.removeObject(forKey: AppStorageKeys.podcastIndexSecret)
        defer {
            if let keychain { KeychainStore.save(keychain, forKey: KeychainKey.podcastIndexSecret) }
            else { KeychainStore.delete(forKey: KeychainKey.podcastIndexSecret) }
            UserDefaults.standard.set(defaults, forKey: AppStorageKeys.podcastIndexSecret)
        }
        body()
    }

    @Test("the move of the PodcastIndex secret keeps the old value when the keychain refuses, and says the sentence")
    func podcastIndexMoveKeepsTheOldValue() {
        withoutThePodcastIndexSecret {
            let old = "pi-old-\(UUID().uuidString)"
            UserDefaults.standard.set(old, forKey: AppStorageKeys.podcastIndexSecret)
            #expect(AppStorageKeys.podcastIndexMovedSecret(keep: Self.refuse)?.reveal() == old, "the secret is read this time")
            #expect(UserDefaults.standard.string(forKey: AppStorageKeys.podcastIndexSecret) == old,
                    "the old value was deleted although the keychain did not take it")
            #expect(KeychainStore.notStoredSentence(forKeys: [KeychainKey.podcastIndexSecret]) != nil, "the refusal says nothing")
        }
    }

    @Test("a PodcastIndex secret the keychain refused reports it and says the sentence")
    func podcastIndexSetterReportsIt() {
        withoutThePodcastIndexSecret {
            #expect(!AppStorageKeys.setPodcastIndexSecret("pi-new", keep: Self.refuse), "the setter reported a secret not taken")
            #expect(KeychainStore.notStoredSentence(forKeys: [KeychainKey.podcastIndexSecret]) != nil, "the refusal says nothing")
        }
    }

    @Test("gpodder stops both buttons, and the PodcastIndex field says the sentence", .needsTheSources)
    func theTwoFormsStop() throws {
        let gpodder = try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/Views/GPodderSettingsView.swift"))
        #expect(gpodder.components(separatedBy: "if sayNotStored() { return }").count - 1 == 2,
                "a button of gpodder goes to the server with a password not kept")
        let source = try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/Views/PodcastSourceView.swift"))
        #expect(source.contains("KeychainStore.notStoredSentence(forKeys: [KeychainKey.podcastIndexSecret])"),
                "the PodcastIndex field does not say the sentence")
        #expect(source.contains("if !AppStorageKeys.setPodcastIndexSecret(newValue)"), "the PodcastIndex field discards its save")
    }

    @Test("the forms say the sentence after a save and when they open; the page of Mär Sync too", .needsTheSources)
    func theFormsSayIt() throws {
        // The three forms ask the sentence of their FormSecret, Pinchflat
        // of the keychain with its keys.
        for (file, setter, asks) in [("Sources/Views/GPodderSettingsView.swift", "AppStorageKeys.setGpodderPassword(password)", "Self.secret.notStoredSentence"),
                                     ("Sources/Views/SubsonicSourceView.swift", "AppStorageKeys.setSubsonicPassword(password)", "Self.secret.notStoredSentence"),
                                     ("Sources/Views/JellyfinSourceView.swift", "AppStorageKeys.setJellyfinPassword(password)", "Self.secret.notStoredSentence"),
                                     ("Sources/Views/PodcastSourceView.swift", "PinchflatClient.setServer(url:", "KeychainStore.notStoredSentence(forKeys:")] {
            let text = try SourceTree.text(SourceTree.root.appendingPathComponent(file))
            #expect(text.contains("if !\(setter)") || text.contains("= \(setter)"), "\(file) discards its save")
            #expect(text.contains(asks), "\(file) does not say the sentence")
        }
        let page = try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/Views/MaerSyncSettingsView.swift"))
        #expect(page.contains("if !MaerSyncSignIn.store(access, owner: account)"), "the page says Signed in for a token not kept")
    }

    @Test("no save into the keychain discards its result, but the ones that delete", .needsTheSources)
    func noSaveIsDiscarded() throws {
        // The setters are read from AppStorageKeys: every `static func set…`
        // whose signature or body writes the keychain.
        let keys = try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/Models/AppStorageKeys.swift"))
        var setters: [String] = []
        var rest = keys[...]
        while let found = rest.range(of: "static func set") {
            let line = rest[found.lowerBound...].prefix { $0 != "\n" }
            let end = rest[found.upperBound...].range(of: "\n    }\n")?.lowerBound ?? rest.endIndex
            let name = String(line.dropFirst("static func ".count).prefix { $0 != "(" })
            if rest[found.lowerBound..<end].contains("KeychainStore.save(") {
                setters.append(name + "(")
                #expect(line.contains("-> Bool {"), "\(name) does not say whether the keychain took it")
            }
            rest = rest[found.upperBound...]
        }
        #expect(setters.count >= 6 && setters.contains("setPodcastIndexSecret("), "the setters were not found: \(setters)")
        let bare = keys.components(separatedBy: "\n").filter {
            $0.trimmingCharacters(in: .whitespaces).hasPrefix("KeychainStore.save(")
        }
        #expect(bare.isEmpty, "AppStorageKeys discards a write into the keychain: \(bare)")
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
