// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// The values of a string catalog in every language, plural form and Siri
/// phrase, so a fence over the texts reads each language alike.
public enum StringCatalog {
    public struct Value: Equatable, Sendable {
        public let key: String
        public let language: String
        /// The plural form, or the place of a Siri phrase; empty for a plain text.
        public let part: String
        public let text: String
    }

    public static let paths = ["Localizable", "AppShortcuts", "InfoPlist"].map { "Sources/\($0).xcstrings" }

    private static func strings(of file: TreeFile) throws -> [String: Any] {
        let json = try JSONSerialization.jsonObject(with: Data(file.text.utf8)) as? [String: Any]
        guard let strings = json?["strings"] as? [String: Any] else {
            throw TreeError.unreadable(file.path, "no `strings` in the catalog")
        }
        return strings
    }

    /// The keys, which are the English texts.
    public static func keys(of file: TreeFile) throws -> [String] { try strings(of: file).keys.sorted() }

    /// The keys that want a translation: not marked as the same in every
    /// language, and still named by the code.
    public static func translatedKeys(of file: TreeFile) throws -> [String] {
        try strings(of: file).filter { _, entry in
            let entry = object(entry)
            return entry["shouldTranslate"] as? Bool != false && entry["extractionState"] as? String != "stale"
        }.keys.sorted()
    }

    /// The keys with a text that waits for its translation: marked `new` in a
    /// language other than English, whatever words stand there until then;
    /// in one language alone where it is named.
    public static func openKeys(of file: TreeFile, in language: String? = nil) throws -> [String] {
        func isOpen(_ value: Any?) -> Bool {
            let holder = object(value)
            return holder["state"] as? String == "new" || holder.values.contains { isOpen($0) }
        }
        return try strings(of: file).filter { _, entry in
            object(object(entry)["localizations"]).contains { $0.key != "en" && $0.key == language ?? $0.key && isOpen($0.value) }
        }.keys.sorted()
    }

    /// The comment of every key that has one.
    public static func comments(of file: TreeFile) throws -> [String: String] {
        try strings(of: file).compactMapValues { object($0)["comment"] as? String }
    }

    /// Every value of the catalog, sorted by key, language and part.
    public static func values(of file: TreeFile) throws -> [Value] {
        var out: [Value] = []
        for (key, entry) in try strings(of: file) {
            for (language, raw) in object(object(entry)["localizations"]) {
                let localization = object(raw)
                func add(_ part: String, _ holder: Any?) {
                    if let text = object(object(holder)["stringUnit"])["value"] as? String {
                        out.append(Value(key: key, language: language, part: part, text: text))
                    }
                }
                add("", localization)
                for (form, unit) in object(object(localization["variations"])["plural"]) { add(form, unit) }
                // A sentence with more than one count carries the forms of
                // each in a substitution.
                for (name, substitution) in object(localization["substitutions"]) {
                    for (form, unit) in object(object(object(substitution)["variations"])["plural"]) { add("\(name).\(form)", unit) }
                }
                for (index, text) in (object(localization["stringSet"])["values"] as? [String] ?? []).enumerated() {
                    out.append(Value(key: key, language: language, part: "\(index + 1)", text: text))
                }
            }
        }
        return out.sorted { ($0.key, $0.language, $0.part) < ($1.key, $1.language, $1.part) }
    }

    private static func object(_ value: Any?) -> [String: Any] { value as? [String: Any] ?? [:] }
}
