// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import OSLog

/// The sentence a person reads about a failure. The ONE place for it.
///
/// `error.localizedDescription` was the fallback at eleven places. For an
/// error without a sentence of its own the system builds "The operation
/// couldn't be completed. (Swift.CancellationError error 1.)" from the type
/// and a number, and that is what reached the screen ("RSSProvider error
/// 404"). Here an error with a sentence keeps it, a platform error keeps the
/// sentence the platform wrote, and everything else is named by its kind in
/// words. Never a type name. A technical cause ends the sentence with the
/// number the system or the server reported, in brackets behind its full
/// stop, the same form on every platform (`with`, the shared vectors);
/// without such a number there is no bracket. The log line has its own
/// rule: `FailureReason`.
///
/// An error that carries the number its server reported says so here.
nonisolated protocol ReportedCode {
    var reportedCode: Int? { get }
}

/// A status of the transfer itself, HTTP or the file's answer: narrower
/// than `ReportedCode`, which also carries a number a body reported.
nonisolated protocol ReportedStatus: ReportedCode {
    var reportedStatus: Int? { get }
}

nonisolated extension ErrorSentence {
    /// The sentence of a source that did not answer, with the code its
    /// server or the system reported: a list of the car, the radio tab, a
    /// refused action.
    static func noAnswer(code: Int?) -> String {
        with(String(localized: "The source did not answer."), code: code)
    }

    /// The sentence of a sign-in the keychain did not take.
    /// Said in the form of every source, Audiobookshelf's included.
    static func notStored(status: Int32?) -> String {
        with(String(localized: "The sign-in could not be stored in the keychain."), code: status.map(Int.init))
    }

    /// The sentence of a sign-out whose access the keychain kept.
    static func notRemoved(status: Int32?) -> String {
        with(String(localized: "The sign-in could not be removed from the keychain."), code: status.map(Int.init))
    }

    /// The sentence of a service's key the keychain did not take, where no
    /// password was in play: the acceptance of a new key and the rounds.
    static func keyNotStored(status: Int?) -> String {
        with(String(localized: "The key of this service could not be stored in the keychain."), code: status)
    }

    /// The sentence after an address of the same server that is no longer
    /// encrypted: the stored sign-in was forgotten (`dropsEncryption`).
    /// Said once on the form after the save, at every source it concerns.
    static var encryptionDropped: String {
        String(localized: "This address is not encrypted, so the stored sign-in was removed. Enter the password again to sign in over it.")
    }

    /// The sentence of an export whose file could not be written, with the
    /// number the system reported (a full disk is 640).
    static func exportFailed(_ error: Error) -> String {
        with(String(localized: "Export failed."), code: code(of: error))
    }

    /// The same at a sign-in, which stopped before its password travelled.
    static func keyNotStoredAtSignIn(status: Int?) -> String {
        with(String(localized: "The key of this service could not be stored in the keychain. Your password was not sent."), code: status)
    }
}

nonisolated enum ErrorSentence {
    /// A sentence and the number the system or the server reported:
    /// `"<sentence> (<code>)"`; without a number, the sentence alone.
    static func with(_ sentence: String, code: Int?) -> String {
        guard let code else { return sentence }
        return "\(sentence) (\(code))"
    }

    /// The number the system or the server reported for `error`, of the
    /// classes the form names; nil for every other. A Swift error carries
    /// none unless it says what its server reported; a cancel is no cause;
    /// the code of a title without a playable file is the app's own.
    static func code(of error: Error) -> Int? {
        if let reported = error as? ReportedCode { return reported.reportedCode }
        // The system's errors: an NSError, or one of its Swift faces
        // (`URLError`, `CocoaError`, `AVError`, `POSIXError`), which are
        // `CustomNSError`; no type of the app is.
        guard type(of: error) is NSError.Type || error is CustomNSError else { return nil }
        let ns = error as NSError
        if ns.domain == NSURLErrorDomain, ns.code == NSURLErrorCancelled || ns.code == NSURLErrorResourceUnavailable {
            return nil
        }
        return ns.code
    }

    static func of(_ error: Error) -> String {
        with(sentence(of: error), code: code(of: error))
    }

    private static func sentence(of error: Error) -> String {
        // A request held back for want of the person's consent to a public
        // plain address: its own case, said in the log, and its sentence
        // sends the person to the address in the settings.
        if let refusal = error as? CleartextRefusal {
            Logger.library.notice("CLEARTEXT refused, no consent host=\(refusal.host, privacy: .public)")
            return String(localized: "This server is reached without encryption. Please confirm it briefly in the settings.")
        }
        if let own = (error as? LocalizedError)?.errorDescription, !own.isEmpty { return own }
        if error is SignInLeft { return String(localized: "The account was changed meanwhile, so the action was cancelled.") }
        if error is CancellationError { return String(localized: "The action was cancelled.") }
        if error is DecodingError { return String(localized: "The server response could not be read.") }
        let ns = error as NSError
        if ns.domain == NSURLErrorDomain {
            if ns.code == NSURLErrorCancelled { return String(localized: "The action was cancelled.") }
            if NetworkReach.withoutNetwork.contains(ns.code) {
                return String(localized: "No internet connection. Please check your network and try again.")
            }
            // The device has a network and this one host does not answer.
            if NetworkReach.isOffline(ns) { return String(localized: "Cannot reach the server.") }
            // A source that finds no playable file in a title says so with
            // this code, built without a sentence of its own.
            if ns.code == NSURLErrorResourceUnavailable {
                return String(localized: "This title has no file that can be played.")
            }
        }
        // A platform error (network, AVFoundation, the file system) carries
        // the sentence its framework wrote; a Swift error without one does
        // not, and the bridge would invent the type-and-number text.
        if let written = ns.userInfo[NSLocalizedDescriptionKey] as? String, !written.isEmpty { return written }
        return String(localized: "Something went wrong. Please try again.")
    }
}

/// The network codes that mean "no way to the server" (no net, timeout, DNS
/// failure), as opposed to real errors like 401 or a broken server format.
/// Here in Models so the sentence above can ask it; `NetworkStatus` asks the
/// same set for the library. The player's notice keeps a set of its own
/// (`PlaybackNotice`).
nonisolated enum NetworkReach {
    static let offlineCodes: Set<Int> = [
        NSURLErrorNotConnectedToInternet,
        NSURLErrorNetworkConnectionLost,
        NSURLErrorTimedOut,
        NSURLErrorCannotConnectToHost,
        NSURLErrorCannotFindHost,
        NSURLErrorDNSLookupFailed,
        NSURLErrorDataNotAllowed,
        NSURLErrorInternationalRoamingOff,
    ]

    /// Those of them that say the device itself has no network. The others
    /// also come from a server that is switched off or a wrong address.
    static let withoutNetwork: Set<Int> = [
        NSURLErrorNotConnectedToInternet, NSURLErrorDataNotAllowed, NSURLErrorInternationalRoamingOff,
    ]

    static func isOffline(_ error: NSError) -> Bool {
        error.domain == NSURLErrorDomain && offlineCodes.contains(error.code)
    }
}
