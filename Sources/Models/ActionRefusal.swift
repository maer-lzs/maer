// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import OSLog

/// An action of the person that the server did not take (rename, delete,
/// remove from a playlist, favorite), with the number the server or the
/// system reported for it. The alert of the refusal says `sentence`.
nonisolated struct ActionRefusal: Equatable, Sendable {
    let code: Int?

    /// The one sentence of a refused action, with its code where there
    /// is one (`ErrorSentence.with`).
    var sentence: String {
        ErrorSentence.with(String(localized: "The source did not answer."), code: code)
    }

    /// Runs `body` through `FetchAnswer`, which logs the reason; a failure
    /// is a refusal, a success or a cancellation is none.
    @MainActor static func of(_ what: String, logger: Logger,
                              _ body: () async throws -> Void) async -> ActionRefusal? {
        var code: Int?
        let done = await FetchAnswer<Void>.of(what, logger: logger) {
            do {
                try await body()
            } catch {
                code = ErrorSentence.code(of: error)
                throw error
            }
        }
        return done.failed ? ActionRefusal(code: code) : nil
    }
}
