// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// The clients of the free catalogues: which question may run where, who
    /// reads what they learned, and what they leave to the decoders.
    @Suite struct CatalogClientFenceTests {
        static let clients = "Sources/Networking/FreeCatalogClients.swift"
        static let decoders = "Sources/Models/FreeCatalogDecoders.swift"
        static let player = "Sources/ViewModels/PlayerViewModel.swift"

        /// The metadata of archive.org is asked in one place, inside a
        /// flight. `liveness` asks for itself: it must stay fresh.
        @Test("every metadata question to archive.org runs inside a flight, liveness alone asks fresh")
        func everyMetadataFetchFlies() throws {
            let address = "archive.org/metadata/"
            let client = try Tree.shared.file(Self.clients)
            try Fence.wholeSet(try Tree.shared.sources(), offenders: [
                TreeFile(path: "Sources/Networking/X.swift", text: #"let url = URL(string: "https://archive.org/metadata/\(id)")"#),
                client.replacing("metadataOnlyFlights.value(for: identifier) {", with: "Self.run {"),
                client.appending("\nfunc again() async throws { _ = try await fetchMetadata(path: \"a\", identifier: \"a\", question: \"a\") }"),
                client.replacing("static func liveness(identifier: String)", with: "static func probe(identifier: String)"),
            ]) { files in
                var found: [String] = []
                for file in files where file.path != Self.clients && file.code.contains(address) {
                    found.append("\(file.path): asks \(address) itself")
                }
                let text = try files.at(Self.clients).squeezed
                var askers: [String] = []
                for hit in text.ranges(of: address) {
                    let name = text[..<hit.lowerBound].range(of: "func ", options: .backwards)
                        .map { String(text[$0.upperBound...].prefix(while: { $0 != "(" })) } ?? "?"
                    askers.append(name)
                }
                if askers.sorted() != ["fetchMetadata", "liveness"] { found.append("the address stands in \(askers.sorted())") }
                let calls = text.components(separatedBy: "await fetchMetadata(").count - 1
                let flying = text.matches(of: #/Flights\.value\(for: identifier\) \{ let answer = try await fetchMetadata\(/#).count
                if calls != flying || calls == 0 { found.append("\(calls) questions, \(flying) inside a flight") }
                return found
            }
        }

        /// A mark has one key; `isDead` and `note` bring every form of an id
        /// to it. `DerivedStores` names the store only to list it.
        @Test("nobody reads the dead marks past isDead and note")
        func nobodyReadsTheMarksBeside() throws {
            let lists = "Sources/Models/DerivedStores.swift"
            let files = try Tree.shared.shipped().filter { $0.name != "DeadCatalogItems.swift" }
            Fence.eachFile(files, offenders: [
                TreeFile(path: "Sources/X.swift", text: "let marks = DeadCatalogItems.marked(defaults: defaults)"),
                TreeFile(path: "Sources/X.swift", text: "defaults.dictionary(forKey: DeadCatalogItems.storeKey)"),
                TreeFile(path: lists, text: "DeadCatalogItems.marked()"),
            ]) { file in
                var found: [String] = []
                if file.code.contains("DeadCatalogItems.marked(") { found.append("reads the marks") }
                if file.path != lists, file.code.contains("DeadCatalogItems.storeKey") { found.append("reads the store of the marks") }
                return found
            }
        }

        /// The questions that nobody asked for by hand: a cell, a queue row
        /// and a tile that appear, a playlist healing in the background, the
        /// car's list. Every other question is deliberate and reaches the
        /// network inside a holdback.
        /// STOCK WITHOUT SINGLE REASONS: the one reason above holds for each.
        static let automatic = [
            "Sources/Views/CatalogTrackCell.swift": 1,
            "Sources/Views/PlayQueueView.swift": 1,
            "Sources/Networking/ArchiveRuntimeService.swift": 1,
            "Sources/Providers/MaerPlaylists.swift": 1,
            "Sources/CarPlay/CarPlaySceneDelegate.swift": 1,
        ]

        @Test("a question is marked automatic only at the named places")
        func theAutomaticMarkStandsOnlyWhereNamed() throws {
            try Fence.wholeSet(try Tree.shared.sources(), offenders: [
                TreeFile(path: "Sources/Views/X.swift", text: "await LookupOccasion.automatic { }"),
                try Tree.shared.file("Sources/Views/PlayQueueView.swift").replacing("LookupOccasion.automatic", with: "LookupOccasion.deliberate"),
            ]) { files in
                var counts: [String: Int] = [:]
                for file in files where file.name != "CoalescedFlights.swift" {
                    let count = file.code.components(separatedBy: "LookupOccasion.automatic").count - 1
                    if count > 0 { counts[file.path] = count }
                }
                return StockDrift.findings(counts: counts, stock: Self.automatic)
            }
        }

        /// Playback that failed in the sight of the person forgets the kept
        /// answer: it may describe a release that is gone.
        @Test("wherever the player says that a track failed it forgets the kept catalogue answer")
        func everySaidFailureForgetsTheAnswer() throws {
            let player = try Tree.shared.file(Self.player)
            Fence.eachFile([player], offenders: [
                player.replacing("showSourceHint(isOnline() ? .trackFailed : .loadFailed(.network))\n            forgetCatalogAnswer()",
                                 with: "showSourceHint(isOnline() ? .trackFailed : .loadFailed(.network))"),
                player.replacing("isOnline() ? cause : .network))\n        forgetCatalogAnswer()", with: "isOnline() ? cause : .network))"),
            ]) { file in
                let text = file.squeezed
                var found: [String] = [], said = 0
                for hint in ["showSourceHint(.trackFailed)", "showSourceHint(isOnline() ? .trackFailed", "Self.loadHint("] {
                    for hit in text.ranges(of: hint) {
                        said += 1
                        let rest = text[hit.upperBound...]
                        let end = rest.range(of: " func ")?.lowerBound ?? rest.endIndex
                        if !rest[..<end].contains("forgetCatalogAnswer()") { found.append("a failure said without forgetting: \(rest.prefix(80))") }
                    }
                }
                if said == 0 { found.append("the player says no failure by these names") }
                return found
            }
        }

        /// The answers to a rebuild that built no queue: playback stops and
        /// says so. Without one the button goes on showing that it plays.
        static let stops = ["self.stopAfterFailedRebuild()", "self.stopAtHeld("]

        @Test("a rebuild after a load failure that builds no queue stops playback, at every place that asks for one")
        func everyFailedRebuildStops() throws {
            let player = try Tree.shared.file(Self.player)
            let ending = " { [weak self] rebuilt in\n            guard let self, !rebuilt else { return }\n            self.stopAfterFailedRebuild()"
            let silent = " { [weak self] rebuilt in\n            guard let self, !rebuilt else { return }"
            Fence.eachFile([player], offenders: [
                player.replacing("reason: \"track failed\")" + ending, with: "reason: \"track failed\")" + silent),
                player.replacing("reason: reason)" + ending, with: "reason: reason)" + silent),
                player.replacing("self.stopAtHeld(index: index, then: then, cause: held.cause)\n                }", with: "}"),
            ]) { file in
                let text = file.squeezed
                var found: [String] = [], asked = 0
                for call in text.ranges(of: "rebuildAfterLoadFailure(from:") {
                    asked += 1
                    // The closure behind the call, to its closing brace.
                    let rest = text[call.upperBound...]
                    guard let open = rest.range(of: ") { [weak self] rebuilt in"),
                          let brace = rest[open.lowerBound...].firstIndex(of: "{") else {
                        found.append("a rebuild whose answer nobody hears: \(rest.prefix(80))")
                        continue
                    }
                    let body = Array(rest[brace...].utf8)
                    let end = SwiftBrackets.closing(body, from: 0) ?? 0
                    let answer = String(decoding: body[...end], as: UTF8.self)
                    if !Self.stops.contains(where: { answer.contains($0) }) { found.append("a failed rebuild ends in silence: \(answer.prefix(120))") }
                }
                if asked == 0 { found.append("the player rebuilds nothing by this name") }
                return found
            }
        }

        /// The dump of the works and the lists of archive.org take minutes.
        /// The mass lane gives a question ten minutes in all, every other
        /// lane ends it after one.
        @Test("every question of the stock fetch goes over the mass lane")
        func theStockTakesTheMassLane() throws {
            let fetch = try Tree.shared.file("Sources/Networking/CatalogStockFetch.swift")
            Fence.eachFile([fetch], offenders: [
                fetch.replacing("HTTP.chunks(for: request, lane: .mass,", with: "HTTP.chunks(for: request, lane: .api,"),
                fetch.appending("\nlet more = try await HTTP.data(for: request)"),
            ]) { file in
                let asked = Self.question.matches(in: file.squeezed).map { $0[0] }
                if asked.isEmpty { return ["the stock fetch asks nothing by these names"] }
                return asked.filter { !$0.contains("lane: .mass") }.map { "asks over another lane: \($0)" }
            }
        }

        static let question = Pattern(#"\bHTTP\.(?:data|chunks)\([^)]*\)"#)

        /// A question per tile cost 43 s a pass. The loaders ask their rows
        /// through the clients handed in, so a run can count them; a client
        /// asked by its name goes past that. What a client remembers is no
        /// question.
        @Test("the loaders of the rows ask no client by its name")
        func theLoadersAskOnlyTheirClients() throws {
            let loaders = try Tree.shared.files(["Sources/ViewModels/FreeCatalogLoader.swift", "Sources/ViewModels/CatalogSourceLoader.swift"])
            Fence.eachFile(loaders, offenders: [
                loaders[0].appending("\n_ = await ArchiveOrgClient.liveness(identifier: id)"),
                loaders[1].appending("\nasync let picture = Artwork.image(for: url)"),
            ]) { file in
                Self.namedClient.matches(in: file.squeezed).map { $0[0] }
                    .filter { $0 != "JamendoClient.rememberedFullCount(" }
                    .map { "asks \($0) itself" }
            }
        }

        static let namedClient = Pattern(#"\b(?:LibriVoxClient|ArchiveOrgClient|GutenbergClient|JamendoClient|MusopenClient|Artwork)\.\w+\("#)

        /// What the cases replace, the app takes by itself: each end asks
        /// where it always did. A library that could not be listed must
        /// throw, or the same book is imported twice.
        @Test("the ends the witnesses replace ask the network where the app does")
        func theAppsOwnEnds() throws {
            let shuffle = try Tree.shared.file("Sources/Providers/CatalogShuffle.swift")
            let importer = try Tree.shared.file("Sources/Providers/LibriVoxImporter.swift")
            let library = "try await AppSession.shared.provider.fetchLibraryItems(libraryId: $0)"
            let ends = [
                shuffle.path: [
                    "{ try await ArchiveOrgClient.popular(query: $0, rows: $1, page: $2, sort: \"random\") }",
                    "{ try await JamendoClient.popularTracks(limit: $0, tags: $1, offset: $2) }",
                    "var albumSongs: CatalogShuffleSongs.AlbumSongs = { await ArchiveMusicLoader.albumSongs(albumId: $0) }",
                ],
                importer.path: ["init(listing: @escaping (String) async throws -> [LibraryItem] = { \(library) },"],
            ]
            Fence.eachFile([shuffle, importer], offenders: [
                shuffle.replacing("sort: \"random\")\n        }\n", with: "sort: \"downloads desc\")\n        }\n"),
                shuffle.replacing("try await JamendoClient.popularTracks(limit: $0, tags: $1, offset: $2)", with: "[]"),
                shuffle.replacing("{ await ArchiveMusicLoader.albumSongs(albumId: $0) }", with: "{ _ in [] }"),
                importer.replacing(library, with: "(try? await AppSession.shared.provider.fetchLibraryItems(libraryId: $0)) ?? []"),
            ]) { file in
                (ends[file.path] ?? []).filter { !file.squeezed.contains($0) }.map { "no longer takes by itself: \($0)" }
            }
        }

        /// Bytes in, entries out: the decoders reach no store, no settings
        /// and no network.
        @Test("the decoders of the free catalogues reach nothing but their bytes")
        func theDecodersStayPure() throws {
            let forbidden = ["CatalogStock", "AppStorageKeys", "ExternalSources", "UserDefaults", "URLSession", "HTTP.",
                             "RequestRetryPolicy", "Logger", "@MainActor"]
            let file = try Tree.shared.file(Self.decoders)
            #expect(file.code.contains("JSONDecoder()"), "nothing decodes in \(Self.decoders)")
            Fence.eachFile([file], offenders: [file.appending("\nlet stock = CatalogStockService.shared")]) { file in
                forbidden.filter(file.code.contains).map { "reaches \($0)" }
            }
        }

        @Test("the clients of the free catalogues leave the decoding to the decoders")
        func theClientsDoNotDecode() throws {
            let file = try Tree.shared.file(Self.clients)
            #expect(file.code.contains("Decoder.decode"), "the clients name no decoder, so the rule has lost its thing")
            Fence.eachFile([file], offenders: [file.appending("\nlet feed = try JSONDecoder().decode(Feed.self, from: data)")]) { file in
                file.code.contains("JSONDecoder") ? ["decodes on its own"] : []
            }
        }
    }
}
