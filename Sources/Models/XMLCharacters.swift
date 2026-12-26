// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// The characters XML names in a text: the five names it knows and every
/// one named by its number. In one pass, so an escaped "&amp;lt;" becomes
/// the "&lt;" it says. An unknown name stays as it is.
nonisolated enum XMLCharacters {
    static func decoded(_ text: String) -> String {
        guard text.contains("&") else { return text }
        return text.replacing(#/&(?:#([0-9]{1,7})|#[xX]([0-9a-fA-F]{1,6})|(amp|lt|gt|quot|apos));/#) { match in
            let whole = String(match.output.0)
            if let name = match.output.3 {
                return switch name {
                case "amp": "&"
                case "lt": "<"
                case "gt": ">"
                case "quot": "\""
                default: "'"
                }
            }
            let code = match.output.1.flatMap { UInt32($0) } ?? match.output.2.flatMap { UInt32($0, radix: 16) }
            guard let code, code != 0, let scalar = Unicode.Scalar(code) else { return whole }
            return String(Character(scalar))
        }
    }
}
