// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import SwiftUI

extension Binding {
    /// The target of a sheet as one row of a list sees it: set only while it
    /// is this row's. A sheet on a `Section` or a `Group` is attached once per
    /// row, so each row carries its own.
    func only<Row: Identifiable>(_ row: Row) -> Binding<Row?> where Value == Row? {
        Binding<Row?>(
            get: { wrappedValue?.id == row.id ? wrappedValue : nil },
            set: { wrappedValue = $0 })
    }
}
