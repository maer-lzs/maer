// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// Which music server answers a question, and what an id of one is.
    @Suite struct MusicServerFenceTests {
        /// The code without the contents of its texts and without comments at
        /// the end of a line, with no space around a dot.
        static func bare(_ file: TreeFile) -> String {
            file.code.replacingOccurrences(of: #""(?:[^"\\\n]|\\.)*""#, with: "\"\"", options: .regularExpression)
                .replacingOccurrences(of: #"//[^\n]*"#, with: "", options: .regularExpression)
                .replacingOccurrences(of: #"\s*\.\s*(?=[A-Za-z_])"#, with: ".", options: .regularExpression)
        }

        static func count(_ pattern: String, in text: String) throws -> Int {
            try NSRegularExpression(pattern: pattern).numberOfMatches(in: text, range: NSRange(text.startIndex..., in: text))
        }

        /// The files that may name one server, each with its reason.
        static let namesAServer = [
            "Sources/AppSession.swift": "the door: it chooses the server",
            "Sources/Providers/SubsonicProvider.swift": "the server itself",
            "Sources/Providers/JellyfinProvider.swift": "the server itself",
            "Sources/Views/SubsonicSourceView.swift": "the settings page of this server",
            "Sources/Views/JellyfinSourceView.swift": "the settings page of this server",
            "Sources/UITestSeed.swift": "the seed of the journeys stands for one server",
        ]

        @Test("no general surface names one of the two music servers")
        func noGeneralSurfaceNamesAServer() throws {
            let offender = TreeFile(path: "Sources/Views/X.swift", text: "let songs = await SubsonicProvider.shared.songItems(forItemId: id)")
            let files = try Tree.shared.sources().filter { Self.namesAServer[$0.path] == nil }
            Fence.eachFile(files, offenders: [offender]) { file in
                ["SubsonicProvider.shared", "JellyfinProvider.shared", "subsonicProvider", "jellyfinProvider"]
                    .filter { file.code.contains($0) }.map { "names \($0)" }
            }
        }

        /// A question to the music source of the DEVICE, whoever receives it;
        /// the door per item is called with an argument and does not count. The
        /// car asks the same question through its table of readings.
        static let deviceQuestion = #"(?:\.musicProvider(?![A-Za-z0-9_(])|\breads\.music\(\))"#

        private static func asksTheDevice(_ file: TreeFile) -> Bool { file.code.contains("musicProvider") || file.code.contains("reads.music()") }

        /// Where the device's music source is meant: whole lists and shelves,
        /// never a title, which carries its server in its id.
        // STOCK WITHOUT SINGLE REASONS: the sentence above covers every entry.
        static let deviceQuestions: [String: Int] = [
            "Sources/Views/HomeView.swift": 1,
            "Sources/Views/Music/MusicViewModel.swift": 1,
            "Sources/Views/Music/MusicLibraryPages.swift": 5,
            "Sources/Views/Music/MusicView.swift": 1,
            "Sources/ViewModels/SearchDoor.swift": 4,
            // The start of the source, and the plays that wait for it.
            "Sources/ViewModels/AppHousekeeping.swift": 1,
            // Five lists, and the reading itself.
            "Sources/CarPlay/CarPlaySceneDelegate.swift": 6,
        ]

        @Test("the device's music source is asked for lists alone, never about a title")
        func theDeviceIsAskedForListsAlone() throws {
            let grown = TreeFile(path: "Sources/Views/Music/MusicAlbumView.swift", text: "let music = session\n    .musicProvider\n_ = music.artistInfo(artistId: a)")
            let car = TreeFile(path: "Sources/CarPlay/Planted.swift", text: "let music = reads.music()\n_ = music.artistInfo(artistId: a)")
            let gone = TreeFile(path: "Sources/Views/HomeView.swift", text: "_ = session.musicProvider(for: id).genres() // .musicProvider")
            try Fence.wholeSet(Tree.shared.sources(), offenders: [grown, car, gone]) { files in
                var counts: [String: Int] = [:]
                for file in files where Self.asksTheDevice(file) {
                    let count = try Self.count(Self.deviceQuestion, in: Self.bare(file))
                    if count > 0 { counts[file.path] = count }
                }
                return StockDrift.findings(counts: counts, stock: Self.deviceQuestions)
            }
        }

        /// Questions that carry only a server's raw number: two servers can
        /// hand out the same one, so they go to the door per item.
        static let rawQuestions = ["artistAlbums", "artistInfo", "topSongs", "artist(forId", "coverURL(coverArtId", "itemId(playlistId",
                                   "itemId(songId", "itemId(artistId", "streamURL(forContentPath", "lyrics(songId",
                                   "fetchLibraryItems(libraryId", "fetchLibraryItemsPage"]

        static func rawToTheDevice(_ file: TreeFile) throws -> Int {
            guard asksTheDevice(file) else { return 0 }
            let code = bare(file)
            var receivers = [deviceQuestion]
            let binding = try NSRegularExpression(pattern: #"let\s+(\w+)\s*(?::[^=\n]+)?=\s*[\w.]*"# + deviceQuestion)
            for match in binding.matches(in: code, range: NSRange(code.startIndex..., in: code)) {
                if let name = Range(match.range(at: 1), in: code) { receivers.append(#"(?<![\w.])"# + code[name]) }
            }
            let questions = rawQuestions.map { NSRegularExpression.escapedPattern(for: $0) }.joined(separator: "|")
            return try receivers.reduce(0) { try $0 + count($1 + #"\.(?:"# + questions + #")(?!\w)"#, in: code) }
        }

        @Test("no question with a server's raw number goes to the device's music source")
        func noRawNumberGoesToTheDevice() throws {
            let straight = TreeFile(path: "Sources/X.swift", text: "_ = await AppSession.shared.musicProvider.artistInfo(artistId: a.id)")
            let bound = TreeFile(path: "Sources/X.swift", text: "let music = AppSession.shared.musicProvider\nlet u = music.coverURL(coverArtId: c)")
            let car = TreeFile(path: "Sources/X.swift", text: "let provider = reads.music()\nlet all = await provider.artistAlbums(artistId: a.id)")
            let broken = TreeFile(path: "Sources/X.swift", text: "_ = AppSession.shared\n  .musicProvider\n  .lyrics(songId: s)")
            try Fence.eachFile(Tree.shared.sources(), offenders: [straight, bound, car, broken]) { file in
                try Self.rawToTheDevice(file) > 0 ? ["a raw number asked of the device's source"] : []
            }
        }

        @Test("outside the providers nobody builds the id of an artist or a playlist from a raw number")
        func noIdIsBuiltFromARawNumber() throws {
            let offender = TreeFile(path: "Sources/Views/X.swift", text: "let id = music.itemId(playlistId: playlist.id)")
            let files = try Tree.shared.sources().filter { !$0.path.hasPrefix("Sources/Providers/") }
            Fence.eachFile(files, offenders: [offender]) { file in
                [".itemId(playlistId:", ".itemId(artistId:"].filter { file.code.contains($0) }.map { "builds an id by \($0)" }
            }
        }

        @Test("a portrait is kept under the id that carries its server")
        func portraitsLieUnderTheCarriedId() throws {
            let raw = TreeFile(path: "Sources/Views/Music/X.swift", text: "await service.portraitURL(\n    artistKey: artist.id, name: nil)")
            let none = TreeFile(path: "Sources/Views/Music/MusicBrowseViews.swift", text: "struct MusicArtistsView {}")
            try Fence.wholeSet(Tree.shared.sources(), offenders: [raw, none]) { files in
                let calls = files.flatMap { file in
                    file.squeezed.components(separatedBy: ".portraitURL(").dropFirst().map { (file.path, $0.prefix { $0 != "," }) }
                }
                return (calls.isEmpty ? ["nobody asks for a portrait"] : [])
                    + calls.filter { !$0.1.hasSuffix(".itemId") }.map { "\($0.0): a portrait under \($0.1)" }
            }
        }

        /// The files that may spell the namespace of a Subsonic id: a file
        /// that spells it can take an id apart, and only the door may, or an
        /// id stored before a server's update reaches it in the old form.
        static let spellsAnId = [
            "Sources/Providers/SubsonicProvider.swift": "the door: it takes a stored id apart",
            "Sources/Models/ItemNamespace.swift": "the namespaces themselves",
            "Sources/Models/UserChoiceSync.swift": "the test harness's seed ids, kept out of the sync",
            "Sources/UITestSeed.swift": "the test harness's seed ids",
        ]

        @Test("only the door spells a stored Subsonic id")
        func onlyTheDoorSpellsAStoredId() throws {
            let offender = TreeFile(path: "Sources/X.swift", text: #"let raw = String(id.dropFirst("sub:song:".count))"#)
            let gone = TreeFile(path: "Sources/UITestSeed.swift", text: "enum UITestSeed {}")
            try Fence.wholeSet(Tree.shared.sources(), offenders: [offender, gone]) { files in
                Set(files.filter { $0.code.contains("\"sub:") }.map(\.path)).symmetricDifference(Self.spellsAnId.keys)
                    .sorted().map { "\($0): spells a stored id, or no longer does" }
            }
        }

        static let family = "Sources/Models/MediaFamily.swift"

        /// The kinds of ids a provider hands out: `kind: "x"` and `"jf:x:"`.
        static func kinds(of file: TreeFile, namespace: String) throws -> Set<String> {
            let pattern = try NSRegularExpression(pattern: #"kind: "([a-z]+)"|"\#(namespace)([a-z]+):"#)
            let text = file.code
            return Set(pattern.matches(in: text, range: NSRange(text.startIndex..., in: text)).flatMap { match in
                (1...2).compactMap { Range(match.range(at: $0), in: text).map { String(text[$0]) } }
            })
        }

        /// The entries of one namespace in the table `serverKinds`.
        static func listed(_ namespace: String, in file: TreeFile) throws -> Set<String> {
            let text = file.squeezed
            let name = namespace == "jf:" ? "ItemNamespace.jellyfinNamespace" : "ItemNamespace.subsonicNamespace"
            guard let table = text.range(of: "serverKinds"),
                  let row = text.range(of: "\(name): [", range: table.upperBound..<text.endIndex) else { return [] }
            let entries = String(text[row.upperBound...].prefix { $0 != "]" })
            let pattern = try NSRegularExpression(pattern: #""([a-z]+)":"#)
            return Set(pattern.matches(in: entries, range: NSRange(entries.startIndex..., in: entries))
                .compactMap { Range($0.range(at: 1), in: entries).map { String(entries[$0]) } })
        }

        @Test("every kind of id a music provider hands out has its family")
        func everyKindHasAFamily() throws {
            let providers = ["jf:": "Sources/Providers/JellyfinProvider.swift", "sub:": "Sources/Providers/SubsonicProvider.swift"]
            let files = try Tree.shared.files([Self.family] + providers.values.sorted())
            let video = try Tree.shared.file("Sources/Providers/JellyfinProvider.swift").appending("\nlet id = \"jf:video:\\(raw)\"")
            let bare = TreeFile(path: Self.family, text: "enum MediaFamily {}")
            try Fence.wholeSet(files, offenders: [video, bare]) { files in
                guard let table = files.first(where: { $0.path == Self.family }) else { return ["no table of the families"] }
                return try providers.sorted { $0.key < $1.key }.flatMap { namespace, path -> [String] in
                    guard let provider = files.first(where: { $0.path == path }) else { return ["no \(path)"] }
                    let issued = try Self.kinds(of: provider, namespace: namespace)
                    if issued.isEmpty { return ["\(path) hands out no kind: the fence reads it wrong"] }
                    return try issued.subtracting(Self.listed(namespace, in: table)).sorted().map { "\(namespace)\($0) has no family" }
                }
            }
        }

        /// The lines that pick a type's glyph within four lines of a question
        /// about where a title comes from.
        static func picksByExclusion(_ file: TreeFile) throws -> [Int] {
            let glyph = try NSRegularExpression(pattern: #""(book\.closed|music\.note|mic|dot\.radiowaves\.left\.and\.right|waveform|waveform\.and\.mic|opticaldisc(\.fill)?)""#)
            let asks = try NSRegularExpression(pattern: #"ItemNamespace\.is|MediaFamily\.of\(|isJamendo|\.owns\(itemId:|\.hasPrefix\((FreeCatalog\.|ItemNamespace\.|"(sub|jf|rss|abspod|radio|lv|lva|jam|gut|local):)"#)
            func has(_ pattern: NSRegularExpression, _ line: String) -> Bool {
                pattern.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) != nil
            }
            let lines = file.lines.map { $0.trimmingCharacters(in: .whitespaces).hasPrefix("//") ? "" : $0 }
            return lines.indices.filter { has(glyph, lines[$0]) && lines[max(0, $0 - 4)...$0].contains { has(asks, $0) } }.map { $0 + 1 }
        }

        @Test("no placeholder is picked by exclusion beside a question of origin")
        func noPlaceholderByExclusion() throws {
            let byRow = TreeFile(path: "Sources/Views/X.swift", text: "if ItemNamespace.isPodcastEpisode(item.id) { return \"mic\" }\nreturn \"book.closed\"")
            let byPrefix = TreeFile(path: "Sources/Views/X.swift", text: "placeholderSystemImage: item.id.hasPrefix(FreeCatalog.jamendoPrefix)\n    ? \"music.note\" : \"book.closed\",")
            let byOwner = TreeFile(path: "Sources/Views/X.swift", text: "symbol: session.musicProvider(for: id).owns(itemId: id)\n    ? \"music.note\" : \"waveform.and.mic\",")
            try Fence.eachFile(Tree.shared.sources(), offenders: [byRow, byPrefix, byOwner]) { file in
                try Self.picksByExclusion(file).map { "line \($0) picks a placeholder past the one rule" }
            }
        }

        static let names = "Sources/Models/MusicSourceName.swift"

        @Test("the table of the known music servers stands once")
        func oneTableOfTheKnownServers() throws {
            let copy = TreeFile(path: "Sources/Views/X.swift", text: "let names = [\"navidrome\": \"Navidrome\"]")
            let second = TreeFile(path: "Sources/Models/X.swift", text: "enum MusicServerName {}")
            let gone = TreeFile(path: Self.names, text: "enum MusicSourceName {}")
            try Fence.wholeSet(Tree.shared.sources(), offenders: [copy, second, gone]) { files in
                let tables = files.filter { $0.code.contains("\"navidrome\": \"Navidrome\"") }.map(\.path)
                return (tables == [Self.names] ? [] : ["the table stands in \(tables)"])
                    + files.filter { $0.code.contains("enum MusicServerName") }.map { "\($0.path): a second answer to a server's name" }
            }
        }
    }
}
