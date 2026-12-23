// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// A genre is one word without its place: "History" became the history of a
    /// browser in French and Italian, "Plays" the count of playbacks. Every genre
    /// carries a comment in the catalog, so a translator knows what it means.
    @Suite struct GenreCommentsFenceTests {
        private static let key = Pattern(#"String\(localized: "([^"\\]+)"\)"#)
        private static let axis = "Sources/Models/CatalogGenreAxis.swift"
        private static let directory = "Sources/Providers/PodcastDirectory.swift"
        private static let catalog = "Sources/Localizable.xcstrings"

        @Test("every genre of the catalogs and of the podcasts carries a comment in the catalog")
        func everyGenreHasAComment() throws {
            let files = try Tree.shared.files([Self.axis, Self.directory, Self.catalog])
            try Fence.wholeSet(files, offenders: [
                files.at(Self.axis).appending("\nlet x = String(localized: \"A genre nobody explained\")"),
                files.at(Self.directory).replacing("enum PodcastGenres {", with: "enum PodcastGenres {\nlet x = String(localized: \"Another one\")"),
                files.at(Self.directory).replacing("enum PodcastGenres {", with: "enum Elsewhere {"),
            ]) { files in
                let comments = try StringCatalog.comments(of: files.at(Self.catalog))
                guard let podcasts = try files.at(Self.directory).declaration("enum PodcastGenres") else { return ["no podcast genres read"] }
                let texts = [try files.at(Self.axis).code, podcasts]
                let genres = Set(texts.flatMap { Self.key.matches(in: $0) }.map { $0[1] })
                guard genres.count >= 45 else { return ["only \(genres.count) genres read"] }
                return genres.sorted().filter { (comments[$0] ?? "").isEmpty }.map { "\($0) carries no comment" }
            }
        }

        @Test("History is the genre in French and Italian, Plays the theatre in French")
        func theGenresReadAsGenres() throws {
            let wanted = [("History", "fr", "Histoire"), ("History", "it", "Storia"), ("Plays", "fr", "Théâtre")]
            let file = try Tree.shared.file(Self.catalog)
            try Fence.eachFile([file], offenders: [file.replacing("\"Histoire\"", with: "\"Historique\""), file.replacing("\"Théâtre\"", with: "\"Lectures\"")]) { file in
                let values = try StringCatalog.values(of: file)
                return wanted.filter { want in
                    !values.contains { $0.key == want.0 && $0.language == want.1 && $0.part.isEmpty && $0.text == want.2 }
                }.map { "\($0.0) is not \($0.2) in \($0.1)" }
            }
        }
    }
}
