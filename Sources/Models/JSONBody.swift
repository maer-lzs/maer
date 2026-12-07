// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// The one way an object becomes JSON bytes: it throws for an object JSON
/// cannot carry (a number that is infinite or undefined, a value of no JSON
/// type). `JSONSerialization` raises an exception for such an object, which
/// stops the app and passes through a `try?`. Pure.
nonisolated enum JSONBody {
    struct NotJSON: Error {}

    static func data(_ object: Any, options: JSONSerialization.WritingOptions = []) throws -> Data {
        // A fragment (a single value) is checked inside an array: the check
        // takes only an array or a dictionary at the top.
        let checked: Any = options.contains(.fragmentsAllowed) ? [object] : object
        guard JSONSerialization.isValidJSONObject(checked) else { throw NotJSON() }
        return try JSONSerialization.data(withJSONObject: object, options: options)
    }
}
