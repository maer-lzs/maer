// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import TreeReader

/// What a file asks of the session: `AppSession.shared` by name, or a name
/// of the file's own bound to it. Comments are out, and the whitespace
/// around a dot is closed, so a break in the expression hides nothing. A
/// binding to a member (`let music = AppSession.shared.musicProvider`) is no
/// name of the session.
enum SessionReads {
    private static let dot = Pattern(#"\s*\.\s*"#)
    private static let alias = Pattern(#"\b(?:let|var)\s+(\w+)\s*(?::\s*AppSession)?\s*=\s*AppSession\.shared\b(?!\s*\.)"#)

    static func found(_ members: [String], in file: TreeFile) -> [String] {
        guard file.text.contains("AppSession") else { return [] }
        let code = dot.replacing(in: file.uncommented, with: ".")
        let names = ["AppSession.shared"] + alias.matches(in: code).map { $0[1] }
        return names.flatMap { name in
            members.flatMap { member in
                Array(repeating: "\(name).\(member)", count: code.components(separatedBy: "\(name).\(member)").count - 1)
            }
        }
    }

    static func count(of members: [String], in file: TreeFile) -> Int { found(members, in: file).count }
}
