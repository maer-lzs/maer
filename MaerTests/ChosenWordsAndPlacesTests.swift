// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import SwiftUI
import Testing
@testable import Maer

/// The chosen form of several surfaces: a damaged held key asks like a
/// changed one, the sentences of an unreadable key, the folder sheet's
/// short values and its title, the line of a folder that plays all unheard,
/// and a place in the settings for the suggested folders.
@MainActor
struct ChosenWordsAndPlacesTests {
    @Test("a damaged held key asks like a changed one, with not readable as the held side; accepting the offered holds it; an unreadable one still stops")
    func damagedKeyAsks() {
        #expect(ServiceKeyTrust.meeting(pin: .damaged, offered: "K", accepting: nil) == .ask(held: ServiceKeyTrust.unreadableHeld, offered: "K"))
        #expect(ServiceKeyTrust.meeting(pin: .damaged, offered: "K", accepting: "K") == .hold("K"))
        #expect(ServiceKeyTrust.meeting(pin: .unreadable, offered: "K", accepting: "K") == .stopUnreadable)
        #expect(ServiceKeyTrust.meeting(pin: .held("H"), offered: "K", accepting: nil) == .ask(held: "H", offered: "K"))
        #expect(ServiceKeyTrust.meeting(pin: .held("K"), offered: "K", accepting: nil) == .proceed)
        #expect(ServiceKeyTrust.meeting(pin: .none, offered: "K", accepting: nil) == .hold("K"))
    }

    /// A damaged key does not heal by reading it again; the next sign-in
    /// asks for it like a changed one (`damagedKeyAsks`). So the page says
    /// that, and the key that cannot be read now keeps its sentence.
    @Test("a damaged held key says the next sign-in confirms it, an unreadable one says it cannot be read now, a held one shows itself")
    func aDamagedKeySaysTheNextSignIn() {
        let unreadable = "The stored key cannot be read right now."
        let damaged = "The stored key is damaged. At the next sign-in you confirm the key of this service again."
        #expect(MaerSyncSettingsView.line(of: .unreadable) == LocalizedStringKey(unreadable))
        #expect(MaerSyncSettingsView.line(of: .damaged) == LocalizedStringKey(damaged))
        #expect(MaerSyncSettingsView.line(of: .held("K")) == nil && MaerSyncSettingsView.line(of: .none) == nil)
        #expect(CountPluralTests.said(damaged, "de")
                == "Der gespeicherte Schlüssel ist beschädigt. Bei der nächsten Anmeldung bestätigst du den Schlüssel dieses Dienstes neu.")
        #expect(CountPluralTests.said(unreadable, "de") != unreadable)
    }

    @Test("a held key that is no key is named in words, a real one is shown")
    func signInAsksTheRule() {
        #expect(MaerSyncSettingsView.words(forHeld: ServiceKeyTrust.unreadableHeld) == LocalizedStringKey("not readable"))
        #expect(MaerSyncSettingsView.words(forHeld: "ab12") == nil)
    }

    @Test("the folder sheet offers short values and carries the folder's name as its title")
    func folderSheet() {
        #expect(AddShowToFolderSheet.label(of: .newestPerShow) == LocalizedStringKey("Newest per show"))
        #expect(AddShowToFolderSheet.label(of: .allUnheard) == LocalizedStringKey("All unheard"))
        #expect(AddShowToFolderSheet.title(editing: "Krimi", addsShow: true) == Text(verbatim: "Krimi"))
        #expect(AddShowToFolderSheet.title(editing: nil, addsShow: true) == Text("Add to Folder"))
        #expect(AddShowToFolderSheet.title(editing: nil, addsShow: false) == Text("New Folder"))
    }

    @Test("a folder that plays all unheard says so under its play")
    func allUnheardLine() {
        #expect(PodcastFolderPlay.line(for: .allUnheard) == String(localized: "Plays every unheard episode, oldest first."))
    }

    @Test("the preview of suggested folders opens from the settings with any suggestion, whatever the count of subscriptions")
    func previewFromTheSettings() {
        #expect(SmartFolderSuggestion.offersPreview(suggestions: 1))
        #expect(!SmartFolderSuggestion.offersPreview(suggestions: 0))
    }
}
#endif
