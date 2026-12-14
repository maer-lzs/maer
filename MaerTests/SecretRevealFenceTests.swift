// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// A ratchet on the places where a secret comes out: `.reveal()` stands
/// only in the files of the stock, each with its count and reason. The
/// stock of the plain holders (`SecretHolderFenceTests`) only falls; this
/// one may rise, but only in a slice that lowers the holders, and each new
/// door is named below with its reason. One door per kind: a body is built
/// in one place, not field by field.
///
/// Doors of the Mär Sync slice (holders in MaerSyncClient.swift 2 to 0):
/// - the `Bearer` header in `MaerSyncHeaders.authorization`, for every
///   request and the socket's first frame: the service reads the token there;
/// - the JSON body of the sign-in and of a password change, built in one
///   function: the service reads the proof there, and in the move the
///   password in force;
/// - the keychain write after a sign-in in `MaerSyncSignIn.store`: writes
///   stay `String`.
/// Gone: the reveal in `MaerSyncAccessRead.of`, the keychain's `Secret`
/// goes into the access as it is.
///
/// Doors of the gpodder slice (holders in GPodderClient.swift 1 to 0 and
/// in AppStorageKeys.swift 6 to 5):
/// - the `Basic` header in `GPodderClient.basicAuthorization`, for every
///   request: the server reads name and password there;
/// - the password field of `GPodderSettingsView`, prefilled with the stored
///   password as today: a secure field edits a string.
/// Gone: the reveal in the getter of the gpodder password; the account
/// switch compares two secrets and reveals nothing.
///
/// Doors of the Subsonic slice (holders in SubsonicClient.swift 1 to 0 and
/// in AppStorageKeys.swift 5 to 4):
/// - the sign-in items of every request in `SubsonicClient.requestURL`: the
///   server reads the token `md5(password + salt)` or, in key mode, the key
///   itself there; one reveal for both;
/// - the password field of `SubsonicSourceView`, prefilled with the stored
///   password as today.
/// Gone: the reveal in the getter of the Subsonic password. Without a
/// stored password the client holds none and asks as today with an empty
/// one.
///
/// Doors of the Jellyfin slice (holders in JellyfinClient.swift 2 to 0, in
/// JellyfinModels.swift 2 to 0, in AppStorageKeys.swift 4 to 2), four kinds
/// in the client, one counted door each:
/// - the `Authorization: MediaBrowser …, Token=` header of every request
///   with a token: the server reads the token there;
/// - the media addresses (`ApiKey`): they go to the player, the downloads
///   and the image loader; the image cache keeps the token out of its file
///   names (`ImageCacheKeyTests`); no fence holds them out of a log line or
///   a page yet, that fence is the next item;
/// - the body of the sign-in by name: the server reads the password there;
/// - the Quick Connect secret, in the query of the look and the body of the
///   trade, through one helper;
/// - in the provider, the token into the keychain after a sign-in;
/// - the password field of `JellyfinSourceView`, prefilled as today.
/// The decoders of the two answers read a string into a secret: an entry,
/// not a door.
///
/// Doors of the Audiobookshelf slice (holders in APIClient.swift 1 to 0, in
/// AudiobookshelfModels.swift 2 to 0, in AuthViewModel.swift 4 to 2; the
/// two left are the fields of the form), two kinds in the client, one
/// counted door each:
/// - the `Authorization: Bearer` header: the five requests of the client
///   and the stream (`streamAuthHeaders` in `ABSProvider.swift`) take it
///   from one helper;
/// - the media addresses (`token` in the query of covers and author
///   images), from one helper;
/// - in `AuthViewModel`, the token into the keychain after a sign-in
///   (password, API key or single sign-on, all through `adopt`).
/// Gone: the two reveals of the stored token on its way into the client;
/// the client takes the secret.
///
/// Doors of the PodcastIndex slice (holders in AppStorageKeys.swift 2 to 0
/// and in PodcastDirectory.swift 1 to 0):
/// - the signature in `PodcastIndexDirectory.authHeader`: `SHA1(key +
///   secret + date)`, only the hash travels;
/// - the field of `PodcastSourceView` for the secret, prefilled as today.
/// Gone: the reveal in the getter of the stored secret; the value built
/// into the app goes into a secret as well.
///
/// Doors of the last slice, the password of a private feed in the block
/// Mär Sync carries (holders in FeedAuthBlock.swift 1 to 0):
/// - the field `p` of the block in `FeedAuthBlock.encode`, sealed before it
///   travels;
/// - the keychain line „user\npassword“ in `Credentials.keychainLine`: the
///   live write, the resting write and the write for a new owner take it,
///   none sets the password into a string itself (an interpolated secret
///   writes dots, and a read back of the same dots does not notice;
///   `FeedAuthBlockSecretTests` holds each write to the plain line).
///
/// The limit: the fence counts the call by its text, outside comments. A
/// value taken out another way (reflection, an unsafe cast) passes it.
struct SecretRevealFenceTests {
    /// The calls of `.reveal()` on the lines of a text, outside comments.
    nonisolated static func reveals(in text: String) -> Int {
        text.split(separator: "\n", omittingEmptySubsequences: false).reduce(0) { sum, line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.hasPrefix("//"), !trimmed.hasPrefix("///") else { return sum }
            return sum + trimmed.components(separatedBy: ".reveal()").count - 1
        }
    }

    /// The files that take a secret out, with the count and the reason.
    nonisolated static let stock: [String: (count: Int, reason: String)] = [
        "APIClient.swift": (2, "the Audiobookshelf token in the Bearer header and in the media addresses"),
        "AppStorageKeys+Identity.swift": (1, "a device id or the stock owner read back from the keychain, which hands every item out as a secret"),
        "AuthViewModel.swift": (4, "the stored server address read three times, and the token into the keychain after a sign-in"),
        "DeviceLinkCodeStore.swift": (1, "the code of the device link, checked and handed on"),
        "FeedAuthBlock.swift": (2, "the password of a private feed into the sealed block and into its keychain line"),
        "FeedKeyStore.swift": (1, "the key of the feed block, decoded from base64"),
        "FormSecret.swift": (1, "the stored password of the forms of Subsonic, Jellyfin and gPodder into the field the person edits"),
        "GPodderClient.swift": (1, "the gpodder password in the Basic header of every request"),
        "JellyfinClient.swift": (4, "the Jellyfin token in the header and in the media addresses, the password in the sign-in body, the Quick Connect secret in its request"),
        "JellyfinProvider.swift": (1, "the Jellyfin token into the keychain after a sign-in"),
        "PodcastDirectory.swift": (1, "the PodcastIndex secret into the SHA1 signature of a request; only the hash travels"),
        "PodcastSourceView.swift": (1, "the stored PodcastIndex secret into the field the person edits"),
        "KeychainStore.swift": (2, "the Mär Sync token into the one item of the access and out of it, read back from the keychain"),
        "MaerSyncClient.swift": (2, "the Mär Sync token in its Bearer header, and the body of the sign-in and of a password change"),
        "MaerSyncSignIn.swift": (1, "the Mär Sync token into the keychain after a sign-in"),
        "OutwardServerTag.swift": (1, "the salt of the outward ids, decoded from base64"),
        "PinchflatClient.swift": (2, "the Pinchflat login and route token"),
        "PodcastFeedAuth.swift": (3, "user and password of a private feed, and the read back after a write"),
        "ServiceKeyPin.swift": (1, "the pinned key of the service"),
        "SubsonicApiKeyMove.swift": (2, "the step of the update reads the password field and the key field once, to move the key between them"),
        "SubsonicClient.swift": (1, "the Subsonic secrets: the password into the token, or the key of every request"),
        "SubsonicSourceView.swift": (1, "the stored Subsonic API key into the field the person edits"),
        "SyncHistoryStore.swift": (1, "the id of the device in the sync history"),
        "TokenRenewal.swift": (3, "the renewal token in the header of its renewal, and the renewal token and a renewed access into the keychain"),
    ]

    @Test("Ratchet: a secret comes out only where the stock names it", .needsTheSources)
    func revealsStayInTheStock() throws {
        var counts: [String: Int] = [:]
        for file in ProjectFileIntegrityTests.sourceFiles() {
            let found = Self.reveals(in: try SourceTree.text(file))
            if found > 0 { counts[file.lastPathComponent, default: 0] += found }
        }
        let drift = StockDrift.findings(counts: counts, stock: Self.stock.mapValues(\.count))
        #expect(drift.isEmpty, "a secret comes out beside the stock, or a stock above the count: \(drift)")
    }

    @Test("the fence counts each reveal and lets the definition and a comment pass")
    func theFenceIsCalibrated() {
        #expect(Self.reveals(in: "request.setValue(token.reveal(), forHTTPHeaderField: \"Authorization\")") == 1)
        #expect(Self.reveals(in: "let pair = (user.reveal(), password.reveal())") == 2)
        #expect(Self.reveals(in: "    func reveal() -> String { value }") == 0)
        #expect(Self.reveals(in: "    // token.reveal() goes into the header") == 0)
    }
}
#endif
