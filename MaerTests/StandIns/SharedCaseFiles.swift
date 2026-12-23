// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing

/// A JSON value as the shared case files carry it. Integers only: a
/// decimal number is refused at decoding, because the two `org.json`
/// readers on the Android side read decimals differently (`Double` on the
/// platform, `BigDecimal` on the JVM) and read integers alike.
nonisolated indirect enum JSONValue: Decodable, Sendable, Equatable {
    case null
    case bool(Bool)
    case int(Int)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    init(from decoder: Decoder) throws {
        let single = try decoder.singleValueContainer()
        if single.decodeNil() { self = .null; return }
        if let bool = try? single.decode(Bool.self) { self = .bool(bool); return }
        if let int = try? single.decode(Int.self) { self = .int(int); return }
        if (try? single.decode(Double.self)) != nil {
            throw DecodingError.dataCorruptedError(in: single, debugDescription: "a decimal number; the shared cases carry whole numbers only")
        }
        if let string = try? single.decode(String.self) { self = .string(string); return }
        if let array = try? single.decode([JSONValue].self) { self = .array(array); return }
        self = .object(try single.decode([String: JSONValue].self))
    }

    var string: String? { if case .string(let s) = self { return s }; return nil }
    var int: Int? { if case .int(let i) = self { return i }; return nil }
    var bool: Bool? { if case .bool(let b) = self { return b }; return nil }
    var array: [JSONValue]? { if case .array(let a) = self { return a }; return nil }
    var object: [String: JSONValue]? { if case .object(let o) = self { return o }; return nil }
    var isNull: Bool { if case .null = self { return true }; return false }
    var strings: [String]? { array?.compactMap(\.string) }
    var ints: [Int]? { array?.compactMap(\.int) }
    subscript(key: String) -> JSONValue? { object?[key] }
}

/// One case of a shared file: its fields, named by its slug in the log.
nonisolated struct SharedCase: Sendable, CustomTestStringConvertible {
    let fields: [String: JSONValue]
    var slug: String { fields["slug"]?.string ?? "?" }
    var ask: String { fields["ask"]?.string ?? "" }
    var testDescription: String { slug }
    subscript(key: String) -> JSONValue? { fields[key] }

    /// The field, or a recorded issue that names the case and the field.
    func value(_ key: String) throws -> JSONValue {
        try #require(fields[key], "\(slug): field \(key) missing")
    }
}

/// The shared case files under `MaerTests/Fixtures/Shared`: Swift and
/// Kotlin read the SAME file, neither side transcribes. A file carries a
/// head (`regel`, `pin`, `form`) and its cases, each with a `slug` and an
/// `expect`; `SharedCasesFenceTests` holds the form.
nonisolated enum SharedCases {
    struct File: Decodable {
        let regel: String
        let pin: String
        let form: Int
        let cases: [[String: JSONValue]]
    }

    /// The cases of a file, empty when the file is missing or unreadable;
    /// every witness states the count it expects, so an empty file tears.
    static func cases(_ name: String, area: String = "abos") -> [SharedCase] {
        guard let data = try? CorpusFixture.data(name, ext: "json", subdirectory: "Shared/\(area)"),
              let file = try? JSONDecoder().decode(File.self, from: data) else { return [] }
        return file.cases.map(SharedCase.init(fields:))
    }
}
#endif
