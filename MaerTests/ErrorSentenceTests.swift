// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The sentence a person reads about a failure comes from one place, and it
/// never carries a type name. Since the form of 28.11.2026 a number the
/// system reported stands behind it (`ErrorCodeSentenceTests`).
struct ErrorSentenceTests {
    struct Bare: Error {}
    struct Worded: LocalizedError { var errorDescription: String? { "A sentence of its own." } }
    struct Silent: LocalizedError { var errorDescription: String? { nil } }

    @Test("an action that ended because the account changed says so, not only that it was cancelled")
    func aChangeOfTheAccountIsNamed() {
        #expect(ErrorSentence.of(SignInLeft()) == String(localized: "The account was changed meanwhile, so the action was cancelled."))
        #expect(PodcastSubscriptions.accountChangedSentence != ErrorSentence.of(CancellationError()))
    }

    @Test("an error with a sentence keeps it, a platform error its own, everything else is named by its kind")
    func eachErrorGetsASentence() throws {
        #expect(ErrorSentence.of(Worded()) == "A sentence of its own.")
        #expect(ErrorSentence.of(ItemNotHere.fileGone) == ItemNotHere.fileGone.errorDescription)
        #expect(ErrorSentence.of(CancellationError()) == String(localized: "The action was cancelled."))
        #expect(ErrorSentence.of(URLError(.cancelled)) == String(localized: "The action was cancelled."))
        #expect(ErrorSentence.of(URLError(.notConnectedToInternet))
                == String(localized: "No internet connection. Please check your network and try again.") + " (-1009)")
        let decoding = DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "x"))
        #expect(ErrorSentence.of(decoding) == String(localized: "The server response could not be read."))
        // A source throws this code itself when a title has no playable file.
        #expect(ErrorSentence.of(URLError(.resourceUnavailable))
                == String(localized: "This title has no file that can be played."))
        #expect(ErrorSentence.of(ArchiveDecoder.SearchRefusal(message: "[DEEP_PAGING] x"))
                == String(localized: "archive.org refused the search."))
        let platform = NSError(domain: "AVFoundationErrorDomain", code: -11800,
                               userInfo: [NSLocalizedDescriptionKey: "The operation could not be completed"])
        #expect(ErrorSentence.of(platform) == "The operation could not be completed (-11800)", "the platform's own sentence and its number")
        for bare in [Bare() as Error, Silent()] {
            let sentence = ErrorSentence.of(bare)
            #expect(sentence == String(localized: "Something went wrong. Please try again."), "\(bare)")
            for word in ["Bare", "Silent", "error 1", "("] {
                #expect(!sentence.contains(word), "\(bare) says \(word)")
            }
        }
        // An error of the system without a sentence: the number, never its domain.
        let system = ErrorSentence.of(NSError(domain: "Anything", code: 404))
        #expect(system == String(localized: "Something went wrong. Please try again.") + " (404)")
        #expect(!system.contains("Anything"))
    }

    @Test("offline means the same in every place")
    func offlineIsOneDefinition() {
        #expect(NetworkReach.offlineCodes == [
            NSURLErrorNotConnectedToInternet, NSURLErrorNetworkConnectionLost, NSURLErrorTimedOut, NSURLErrorCannotConnectToHost,
            NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed, NSURLErrorDataNotAllowed, NSURLErrorInternationalRoamingOff,
        ])
        for code in NetworkReach.offlineCodes {
            #expect(NetworkStatus.isOfflineError(URLError(URLError.Code(rawValue: code))))
        }
        #expect(!NetworkStatus.isOfflineError(URLError(.badServerResponse)))
        #expect(!NetworkStatus.isOfflineError(NSError(domain: "Other", code: NSURLErrorTimedOut)))
    }

    @Test("a Jellyfin server that was not reached counts as offline, as a Subsonic one does; one that answered does not")
    func aSilentMusicServerIsOffline() {
        for silent in [SubsonicClient.SubsonicError.network, .neverSent, .unreached(NSURLErrorTimedOut)] {
            #expect(NetworkStatus.isOfflineError(silent), "\(silent)")
        }
        for silent in [JellyfinClient.JellyfinError.network, .neverSent, .unreached(NSURLErrorTimedOut)] {
            #expect(NetworkStatus.isOfflineError(silent), "\(silent)")
        }
        for answered in [JellyfinClient.JellyfinError.auth, .blockedHere, .http(500), .decoding, .signInAgain] {
            #expect(!NetworkStatus.isOfflineError(answered), "\(answered)")
        }
    }
}
#endif
