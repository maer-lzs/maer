// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// What the queue does with one track, asked once per track: the append of
/// planned tracks and the build of a track read the same answer, so a
/// track's sign-in is asked once. Pure.
///
/// A wait says whether the sign-in could be read, because the two readers
/// weigh it differently: the append stops at a plan first, the build
/// names a sign-in that cannot be read first.
nonisolated enum TrackRequest: Equatable, Sendable {
    /// The track has no address.
    case noAddress
    /// A file on the device.
    case local(URL)
    /// A stream: ask this address with these headers.
    case stream(URL, headers: [String: String])
    /// The track needs a plan, and none was asked yet.
    case planNotAsked(signInReadable: Bool)
    /// The plan was asked and is not there, or the end of the stream could
    /// not be asked (`unanswered`).
    case waitsForPlan(unanswered: Bool, signInReadable: Bool)
    /// The server sends the track where its sign-in may not go.
    case refused(SubsonicClient.SubsonicError)
    /// A sign-in the address needs cannot be read now.
    case waitsForSignIn

    /// `headers` is the source's sign-in for the address, nil when it
    /// cannot be read now; `serverNeedsPlan` whether the server has headers
    /// of its own (`ServerHeaders.needsPlan`); `plan` what the planner holds.
    static func of(url: URL?, headers: [String: String]?, serverNeedsPlan: Bool,
                   plan: ServerHeaders.Stream?) -> TrackRequest {
        guard let url else { return .noAddress }
        if url.isFileURL { return .local(url) }
        let readable = headers != nil
        // A stream with server headers or a sign-in, also one in its
        // address, is asked as its plan says; every other at its address.
        let needsPlan = serverNeedsPlan || headers?.isEmpty == false || SignInReach.rides(in: url)
        guard needsPlan else { return headers.map { .stream(url, headers: $0) } ?? .waitsForSignIn }
        switch plan {
        case nil:
            return .planNotAsked(signInReadable: readable)
        case .waiting:
            return .waitsForPlan(unanswered: false, signInReadable: readable)
        case .unanswered:
            return .waitsForPlan(unanswered: true, signInReadable: readable)
        case .refused(let error):
            return .refused(error)
        case .plain:
            return headers.map { .stream(url, headers: $0) } ?? .waitsForSignIn
        case .resolved(let end, let planned):
            return readable ? .stream(end, headers: planned) : .waitsForSignIn
        }
    }
}
