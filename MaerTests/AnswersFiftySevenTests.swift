// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// The question before the subscriptions of this device are removed for the
/// server's list stands in the middle, names what goes, and its red button
/// says what it does.
struct GPodderRemoveQuestionTests {
    @Test("Fence: the removal question is an alert with Cancel and a red Remove, its title without Continue", .needsTheSources)
    func theQuestionIsAnAlert() throws {
        let view = try FetchAnswerTests.squeezedSource("Sources/Views/GPodderConflictResolutionView.swift")
        #expect(view.contains(".alert(Text(\"\\(asking?.removed ?? 0) subscriptions on this device will be removed.\")"),
                "the question is not an alert with the count")
        #expect(!view.contains(".confirmationDialog("), "the question still stands at the bottom")
        #expect(!view.contains("will be removed. Continue?"), "the title still asks Continue")
        #expect(view.contains("Button(\"Remove\", role: .destructive)"), "the red button does not say Remove")
        #expect(view.contains(".accessibilityIdentifier(\"gpodder-conflict-confirm\")"), "the button lost its identifier")
    }
}

/// The line under the Subsonic API key field says what the key does at this
/// address: offered, needs https, signs in alone, or not offered.
struct SubsonicKeyNoteTests {
    static func note(filled: Bool, travels: Bool = true, offered: Bool = false, known: Bool = false,
                     inPlay: Bool = false, withKey: Bool = false) -> SubsonicKeyNote? {
        SubsonicKeyNote.below(keyFilled: filled, keyMayTravel: travels, offered: offered, offerKnown: known,
                              keyInPlay: inPlay, signedInWithKey: withKey)
    }

    @Test("signed in with the key over https: the line says the password is not sent")
    func signedInWithTheKey() {
        #expect(Self.note(filled: true, offered: true, known: true, inPlay: true, withKey: true) == .signedInWithKey)
    }

    @Test("filled over https, the server asked and offers no key: the line says the password signs in")
    func notOffered() {
        #expect(Self.note(filled: true, offered: false, known: true) == .notOffered)
    }

    @Test("what stays: offered with an empty field, plain http with a key in play, and nothing before the server was asked")
    func whatStays() {
        #expect(Self.note(filled: false, offered: true, known: true, inPlay: true) == .offered)
        #expect(Self.note(filled: true, travels: false) == .needsEncryption)
        #expect(Self.note(filled: false, travels: false, inPlay: true) == .needsEncryption)
        #expect(Self.note(filled: false, travels: false) == nil)
        #expect(Self.note(filled: true, offered: false, known: false) == nil, "an unasked server is said to refuse the key")
        #expect(Self.note(filled: false) == nil)
    }

    @Test("Fence: the form takes its line from the rule and says the field's footer", .needsTheSources)
    func theFormAsksTheRule() throws {
        let form = try FetchAnswerTests.squeezedSource("Sources/Views/SubsonicSourceView.swift")
        #expect(form.contains("SubsonicKeyNote.below("), "the form decides its line itself")
        #expect(form.contains("Text(\"Optional. With a key from your server's settings, Mär signs in with it alone and never sends the password. Navidrome 0.65 and newer offers it.\")"),
                "the key field has no footer, or it names a server that is not measured")
        #expect(!form.contains("Nextcloud Music offer it"), "the footer names a server that is not measured")
    }

    @Test("the two new sentences stand in the catalog with their German", .needsTheSources)
    func theSentencesAreTranslated() throws {
        let data = try Data(contentsOf: SourceTree.root.appendingPathComponent("Sources/Localizable.xcstrings"))
        let catalog = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let strings = try #require(catalog["strings"] as? [String: Any])
        let german = [
            "Signed in with the API key. The password is not sent.":
                "Angemeldet mit dem API-Schlüssel. Das Passwort wird nicht gesendet.",
            "This server does not offer sign-in with an API key. Mär signs in with the password.":
                "Dieser Server bietet die Anmeldung mit einem API-Schlüssel nicht an. Mär meldet sich mit dem Passwort an.",
            "This server is reached without encryption. Please confirm it briefly in the settings.":
                "Dieser Server wird unverschlüsselt erreicht. Bestätige das bitte kurz in den Einstellungen.",
        ]
        for (key, de) in german {
            let entry = strings[key] as? [String: Any]
            let localizations = entry?["localizations"] as? [String: Any]
            let unit = (localizations?["de"] as? [String: Any])?["stringUnit"] as? [String: Any]
            #expect(unit?["value"] as? String == de, "\(key) has no German")
        }
    }
}

/// Committing a public plain address in a source's field asks the question
/// right there; a refused request says why in its own sentence.
struct CleartextCommitTests {
    private func defaults() -> UserDefaults {
        let suite = "cleartext-commit-\(UUID().uuidString)"
        let store = UserDefaults(suiteName: suite)!
        store.removePersistentDomain(forName: suite)
        return store
    }

    @Test("committing a public http address without the consent asks; after the consent it asks no more")
    func aPublicPlainAddressAsks() {
        let store = defaults()
        #expect(CleartextConsent.asksOnCommit("http://music.example.com", defaults: store))
        CleartextConsent.give("http://music.example.com", defaults: store)
        #expect(!CleartextConsent.asksOnCommit("http://music.example.com", defaults: store), "the same address asks again")
    }

    @Test("what stays: a home address, a mesh address, https and an empty field never ask")
    func theOthersDoNotAsk() {
        let store = defaults()
        for address in ["http://192.168.1.20:4533", "http://100.64.0.7:13378", "https://music.example.com", ""] {
            #expect(!CleartextConsent.asksOnCommit(address, defaults: store), "\(address) asks")
        }
    }

    @Test("Fence: the address field asks on commit, once for all five sources, and not for Mär Sync or a feed", .needsTheSources)
    func theFieldAsks() throws {
        let field = try FetchAnswerTests.squeezedSource("Sources/Views/CredentialFields.swift")
        #expect(field.contains("CleartextConsent.asksOnCommit("), "the field does not ask the rule")
        #expect(field.contains(".onSubmit"), "the field does not ask on Return")
        let asking = ["Sources/Views/SetupView.swift", "Sources/Views/SubsonicSourceView.swift",
                      "Sources/Views/JellyfinSourceView.swift", "Sources/Views/GPodderSettingsView.swift",
                      "Sources/Views/PodcastSourceView.swift"]
        for path in asking {
            let view = try FetchAnswerTests.squeezedSource(path)
            #expect(view.contains("asksBeforeCleartext: true"), "\(path) does not ask on commit")
        }
        let sync = try FetchAnswerTests.squeezedSource("Sources/Views/MaerSyncSettingsView.swift")
        #expect(!sync.contains("asksBeforeCleartext"), "Mär Sync, https only, asks")
    }
}
#endif
