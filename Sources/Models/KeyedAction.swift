// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// An action handed down the environment, compared by what it is for.
///
/// A closure is not comparable, so SwiftUI takes every new one for a change
/// and evaluates every view that reads it again. Measured on a device: the
/// six push actions of the tabs, made anew at every tab switch, made Start
/// and Music draw their bodies at every switch, hidden or not. Two actions
/// with the same key do the same thing, because what they act on is read
/// when they run (a tab's push reads the tab's path then), not when they
/// were made.
nonisolated struct KeyedAction<Input>: Equatable {
    let key: String
    let run: @MainActor (Input) -> Void

    init(key: String, _ run: @escaping @MainActor (Input) -> Void) {
        self.key = key
        self.run = run
    }

    @MainActor func callAsFunction(_ input: Input) {
        run(input)
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.key == rhs.key
    }

    /// The default of an environment value: does nothing, one key for all.
    static var none: Self {
        KeyedAction(key: "") { _ in }
    }
}

extension KeyedAction where Input == Void {
    @MainActor func callAsFunction() {
        run(())
    }
}
