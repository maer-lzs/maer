// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
@testable import Maer

/// Who is signed in at Audiobookshelf in the stores of a case (`.ownStores`),
/// written as the sign-in of the app writes it, without a request.
@MainActor
enum AbsSignIn {
    static let server = "https://abs.example"

    static func hold(_ user: String = "anna", at server: String = server) {
        AppStorageKeys.set(server, for: AppStorageKeys.absSignedInServer)
        AppStorageKeys.set(user, for: AppStorageKeys.absSignedInUser)
    }

    /// Another person signs in at the same server.
    static func replace(with user: String = "ben") {
        LeftAccounts(defaults: AppStorageKeys.store).note(.init(id: AppStorageKeys.string(AppStorageKeys.absSignedInUser) ?? ""), server: server,
                                                          change: AppStorageKeys.absAccountChanges(at: server), takesMarks: false)
        MusicAccountSwitch.noteAudiobookshelfSwitch()
        AppStorageKeys.noteABSAccountChange(at: server)
        hold(user)
    }

    /// Someone signs in at the same server, and nobody knows yet who.
    static func replaceUnnamed() {
        replace()
        AppStorageKeys.set(nil, for: AppStorageKeys.absSignedInUser)
        AppStorageKeys.set(true, for: AppStorageKeys.absUserUnanswered)
    }
}
#endif
