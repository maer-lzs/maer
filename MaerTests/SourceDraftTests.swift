// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// A typed address on the Subsonic, Jellyfin and gpodder page is a draft
/// until the person signs in: leaving the page stores no switch, the page
/// says "Not saved yet.", the draft stays in the field until the next
/// visit, and only the button stores and switches.
struct SourceDraftTests {
    @Test("leaving the page stores the access only for the stored address and user")
    func leavingKeepsASwitchUnsaved() {
        func leaves(_ address: String, _ user: String) -> Bool {
            SourcePageWrite.savesOnLeaving(addressField: address, userField: user,
                                           storedAddress: "https://music.example.org", storedUser: "hoerer")
        }
        #expect(leaves("https://music.example.org", "hoerer"), "a new password for the same account is lost")
        #expect(!leaves("https://other.example.org", "hoerer"), "a typed address switched on leaving")
        #expect(!leaves("https://music.example.org", "andere"), "a typed user switched on leaving")
        #expect(leaves("", ""), "an empty field is no switch")
    }

    @Test("the page says the address is a draft only when it differs from the stored one")
    func theDraftNoteShowsOnlyForAnotherAddress() {
        #expect(SourcePageWrite.isDraft(field: "https://other.example.org", stored: "https://music.example.org"))
        #expect(!SourcePageWrite.isDraft(field: " https://music.example.org ", stored: "https://music.example.org"))
        #expect(!SourcePageWrite.isDraft(field: "", stored: "https://music.example.org"))
        #expect(!SourcePageWrite.isDraft(field: "https://music.example.org\n", stored: "https://music.example.org"))
        #expect(SourcePageWrite.typed(" https://music.example.org\n") == "https://music.example.org")
        #expect(SourcePageWrite.typed("hoerer \n") == "hoerer")
    }

    @Test("the button says Sign In while a draft stands, Test connection otherwise")
    func theButtonSaysSignInForADraft() {
        #expect(SourcePageWrite.buttonTitle(draft: true) == "Sign In")
        #expect(SourcePageWrite.buttonTitle(draft: false) == "Test connection")
    }

    @Test("the draft outlasts leaving the page under its own key, and never holds a password")
    func theDraftOutlastsLeaving() throws {
        let name = "source-draft-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let draft = SourceDraft.Draft(address: "https://other.example.org", user: "andere")
        SourceDraft.save(draft, service: "subsonic", defaults: defaults)
        #expect(SourceDraft.load(service: "subsonic", defaults: defaults) == draft, "the draft was gone on the next visit")
        SourceDraft.clear(service: "subsonic", defaults: defaults)
        #expect(SourceDraft.load(service: "subsonic", defaults: defaults) == nil, "a signed in draft stayed")
        #expect(!SourceDraft.key(service: "subsonic").lowercased().contains("password"))
    }

    @Test("a draft keeps the address as typed, without the access that stands before its host", arguments: [
        ("https://hoerer:geheim@other.example.org/musik", "https://other.example.org/musik"),
        ("hoerer:geheim@other.example.org", "other.example.org"),
        ("https://hoerer:ge@heim@other.example.org", "https://other.example.org"),
        ("https://hoerer:ge/he#im@other.example.org/musik", "https://other.example.org/musik"),
        ("hoerer:/geheim@other.example.org", "other.example.org"),
        ("https://hoerer:geheim@other.example.org/@musik/", "https://other.example.org/@musik/"),
        ("https://hoerer:ge/heim@other.example.org/@musik/", "https://other.example.org/@musik/"),
        ("hoerer:geheim@other.example.org/x://y", "other.example.org/x://y"),
        ("https:/other.example.org/@musik/", "https:/other.example.org/@musik/"),
        ("https:other.example.org/@musik/", "https:other.example.org/@musik/"),
        ("other.example.org:/@musik/", "other.example.org:/@musik/"),
        ("https://other.example.org:4533 /@musik/", "https://other.example.org:4533 /@musik/"),
        ("http://fd00::1/@musik/", "http://fd00::1/@musik/"),
        ("https://", "https://"),
        ("https://other.example.org/@musik/", "https://other.example.org/@musik/"),
        ("https://other.example.org:4533/@musik/", "https://other.example.org:4533/@musik/"),
        ("https://[fd00::1]:4533/@musik/", "https://[fd00::1]:4533/@musik/"),
    ])
    func theDraftHoldsNoAccess(typed: String, kept: String) {
        let own = OwnDefaults()
        defer { own.remove() }
        SourceDraft.save(SourceDraft.Draft(address: typed, user: "hoerer"), service: "subsonic", defaults: own.defaults)
        #expect(own.defaults.stringArray(forKey: SourceDraft.key(service: "subsonic")) == [kept, "hoerer"])
    }

    @Test("a draft an older build stored with its password loses it where it lies, once it is read")
    func anOlderDraftIsCleaned() {
        let key = SourceDraft.key(service: "subsonic")
        let own = OwnDefaults([key: ["https://hoerer:geheim@other.example.org", "hoerer"]])
        defer { own.remove() }
        let draft = SourceDraft.load(service: "subsonic", defaults: own.defaults)
        #expect(draft == SourceDraft.Draft(address: "https://other.example.org", user: "hoerer"))
        #expect(own.defaults.stringArray(forKey: key) == ["https://other.example.org", "hoerer"], "the password stays in the settings")
    }
}
#endif
