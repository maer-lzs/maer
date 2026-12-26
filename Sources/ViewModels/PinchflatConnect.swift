// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// A press on the form of the Pinchflat server: the sign-in with what was
/// typed, then the mirror of its channels; or the mirror alone, for the
/// server that is set up.
@MainActor
enum PinchflatConnect {
    /// What stands in the fields of the form.
    struct Form {
        var address = ""
        var token = ""
        var user = ""
        var password = ""
    }

    enum Outcome {
        case connected(channels: Int)
        /// The server answered, the keychain did not take the access.
        case notStored(url: URL)
        /// `address`: the one the failed question went to.
        case failed(any Error, address: String)
        /// The pass was ended: disconnected, signed in again, switched off,
        /// another account signed in. Nothing is said.
        case ended
    }

    /// `url` is the address of a sign-in, nil refreshes the channels of the
    /// server that is set up. `form` gives the fields; the access is read
    /// once, before the first answer: what is typed while the server answers
    /// belongs to the next press. `stored` is told what was asked once the
    /// access is kept, before the mirror.
    static func run(_ form: () -> Form, signingInAt url: URL?, stored: (Form) -> Void = { _ in },
                    asking: ((String) async -> Bool)? = nil) async -> Outcome {
        let asked = form()
        let address = (url ?? PinchflatClient.serverURL)?.absoluteString ?? ""
        if let url {
            let kept: Bool
            do {
                kept = try await PinchflatClient.signIn(url: url, typedToken: SourcePageWrite.typed(asked.token),
                                                        typedUser: SourcePageWrite.typed(asked.user),
                                                        password: asked.password)
            } catch is CancellationError {
                // bearable, because the pass was ended on purpose and says nothing
                return .ended
            } catch {
                return .failed(error, address: address)
            }
            // Without the token the server would answer 401, and the form
            // would blame the server: it says what failed instead, and the
            // fields keep what was typed.
            guard kept else { return .notStored(url: url) }
            stored(asked)
        }
        do {
            let count = try await PinchflatSync.mirror(asking: asking)
            // Only a WORKING address is remembered.
            if !address.isEmpty { KnownServers.remember(address, service: .pinchflat) }
            return .connected(channels: count)
        } catch is CancellationError {
            // bearable, because the pass was ended on purpose and says nothing
            return .ended
        } catch {
            return .failed(error, address: address)
        }
    }

    /// The sentence of a failed Pinchflat answer, for the try before storing
    /// and for the mirror after it. `ask` is a seam for a witness; the app
    /// asks the server's address.
    static func sentence(for error: any Error, address: String,
                         ask: @Sendable (URL) async -> AccessGuard.Answer = { await AccessGuard.ask($0) }) async -> String {
        switch error {
        case PinchflatClient.FetchError.unauthorized:
            return await AccessGuard.sentence(
                after: ErrorSentence.with(String(localized: "The server rejected the token or login."), code: 401),
                address: address, ask: ask)
        case PinchflatClient.FetchError.badAnswer:
            return await AccessGuard.sentence(after: String(localized: "The server answered, but not with a channel list."),
                                              address: address, ask: ask)
        case PinchflatClient.FetchError.redirected(let redirect):
            return redirect.sentence
        default:
            // A mesh-only server being away is NORMAL, not an app defect.
            let away = String(localized: "Server not reachable right now. Try again in your home network.")
            // Only a server that stayed silent is asked for the reason: a
            // refused local network looks like one that is away.
            guard case PinchflatClient.FetchError.unreachable = error else { return away }
            return await AccessGuard.sentence(after: away, address: address, ask: ask)
        }
    }
}
