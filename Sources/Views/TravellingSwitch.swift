// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import SwiftUI

extension Binding where Value: Sendable {
    /// The binding of a switch or a picker whose choice travels: a change by the person is
    /// stored and noted with its moment under `key`. A value stored without a
    /// note counts as older than every noted one, so the next round would take
    /// another device's value over it. `note` is the one way into the choices;
    /// a witness hands in its own.
    func travelling(as key: String,
                    note: @escaping @MainActor (Any?, String) -> Void = { AppStorageKeys.noteChoice($0, key: $1) }) -> Binding<Value> {
        Binding(
            get: { wrappedValue },
            set: { chosen in
                wrappedValue = chosen
                note(chosen, key)
            })
    }
}
