// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// Siri hears the bare app name as the German word for "more", so every
/// intent carries a phrase that names the APP ("in der Maer-App",
/// "von der App Maer", "in the Maer app"), and the Info.plist offers spoken
/// alternatives of the name. Measured on a device (GT 14.09.2026): the
/// unregistered form fell to the generic media intent and opened another
/// app. The phrases are string literals in `AppShortcuts.swift`, so the
/// witness reads the source; the plist is read as a plist.
struct AppShortcutPhrasesTests {
    private static var root: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    }

    /// The system's own questions (the sign-in window's question among
    /// them) name the app by its bundle name in the device's language, not
    /// by the display name. The build sets the bundle name from the target
    /// name; the translation in both languages carries „Mär“.
    @Test("the built app carries the name of the bundle in both languages as „Mär“")
    func theBuiltAppNamesItselfMaerInBothLanguages() throws {
        for language in ["de", "en"] {
            let path = try #require(Bundle.main.path(forResource: "InfoPlist", ofType: "strings", inDirectory: nil,
                                                     forLocalization: language), "\(language): no InfoPlist.strings")
            let strings = try #require(NSDictionary(contentsOfFile: path) as? [String: String], "\(language): unreadable")
            #expect(strings["CFBundleName"] == "Mär", "\(language): \(String(describing: strings["CFBundleName"]))")
        }
    }
}
#endif
