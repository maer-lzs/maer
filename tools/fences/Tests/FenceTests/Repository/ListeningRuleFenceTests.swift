// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// The rules of the listening stands and of the holdings beside them that
    /// have one home each: whoever copies one drifts from it in silence.
    @Suite struct ListeningRuleFenceTests {
        private static func planted(_ text: String, name: String = "X.swift") -> TreeFile { TreeFile(path: "Sources/\(name)", text: text) }

        /// The places of a needle with the text behind it, up to a length.
        private static func windows(_ needles: [String], length: Int, in text: String) -> [(line: Int, window: Substring)] {
            needles.flatMap { needle -> [(line: Int, window: Substring)] in
                var out: [(line: Int, window: Substring)] = []
                var search = text.startIndex
                while let hit = text.range(of: needle, range: search..<text.endIndex) {
                    search = hit.upperBound
                    let end = text.index(hit.upperBound, offsetBy: length, limitedBy: text.endIndex) ?? text.endIndex
                    out.append((line: CodeReader.lineNumber(of: hit.lowerBound, in: text), window: text[hit.lowerBound..<end]))
                }
                return out
            }
        }

        // MARK: The entry of a position

        /// The entry of a stand is `[position, timestamp, duration at the
        /// time]`; one with the third value is valid, and a reader that asks
        /// for exactly two discards it. The guard often spans lines.
        @Test("no reader of a stand asks its entry for exactly two values")
        func noPositionReaderChecksForExactlyTwo() throws {
            try Fence.eachFile(Tree.shared.sources(), offenders: [
                Self.planted("guard let entry = d.array(forKey: AppStorageKeys.localPosition(id)) as? [Double],\n      entry.count == 2 else { return nil }"),
            ]) { file in
                guard file.text.contains("localPosition") else { return [] }
                return file.lines.indices.filter { index in
                    file.lines[index].contains("localPosition")
                        && file.lines[index..<min(index + 4, file.lines.count)].joined(separator: " ").contains("count == 2")
                }.map { "line \($0 + 1)" }
            }
        }

        /// The end of a call whose parenthesis is open at `index`. A window of
        /// a fixed size read on into the next function and blamed a writer
        /// for its neighbour's key.
        private static func end(ofCallAt index: String.Index, in text: String) -> String.Index? {
            var depth = 1
            for position in text[index...].indices {
                if text[position] == "(" { depth += 1 }
                if text[position] == ")" { depth -= 1 }
                if depth == 0 { return text.index(after: position) }
            }
            return nil
        }

        /// A list written to the key of a stand by hand: it loses the third value.
        static func rawPositionWriters(_ file: TreeFile) -> [String] {
            let text = file.text
            guard text.contains("localPosition") else { return [] }
            var found: [String] = []
            var search = text.startIndex
            while let hit = text.range(of: ".set(", range: search..<text.endIndex) {
                search = hit.upperBound
                guard let end = end(ofCallAt: hit.upperBound, in: text) else { continue }
                let statement = CodeReader.withoutWhitespace(text[hit.lowerBound..<end])
                if statement.hasPrefix(".set(["), statement.contains("localPosition") {
                    found.append("line \(CodeReader.lineNumber(of: hit.lowerBound, in: text))")
                }
            }
            return found
        }

        @Test("no list literal is written to the key of a stand")
        func noRawArrayIsWrittenToAPositionKey() throws {
            try Fence.eachFile(Tree.shared.sources(), offenders: [
                "UserDefaults.standard.set(\n    [time, Date().timeIntervalSince1970 * 1000],\n    forKey: AppStorageKeys.localPosition(episode.guid)\n)",
                "defaults.set([pos, ts], forKey: AppStorageKeys.localPosition(id))",
            ].map { Self.planted($0) }, rule: Self.rawPositionWriters)
            for passes in [
                "defaults.set(ProgressMark.advancing(a, position: p, duration: d, nowMs: t), forKey: AppStorageKeys.localPosition(id))",
                "defaults.set([position, atMs], forKey: AppStorageKeys.flushedPosition(itemId))\n}\nfunc clear() {\n    defaults.removeObject(forKey: AppStorageKeys.localPosition(itemId))\n}",
            ] {
                #expect(Self.rawPositionWriters(Self.planted(passes)).isEmpty, "\(passes)")
            }
        }

        // MARK: Played

        /// A position held against a length minus a number, whatever the
        /// length is called, and the share at which a book counts as heard.
        /// A line that reads a value of the server says so in a mark.
        static func ownPlayedRules(_ file: TreeFile) -> [String] {
            let thresholds = file.lines.enumerated().flatMap { index, line -> [String] in
                guard line.contains(">=") || line.contains("0.9999"), !line.contains("progress-fence:") else { return [] }
                let code = line.split(separator: "/").first.map(String.init) ?? line
                return (CodeReader.count(#">=\s*[A-Za-z_][A-Za-z0-9_.]*\s*-\s*[0-9]"#, in: code) > 0 ? ["line \(index + 1): against the duration"] : [])
                    + (code.contains("0.9999") ? ["line \(index + 1): the share of a heard book"] : [])
            }
            // The last value of an entry is its duration, not its moment.
            let lastValues = windows(["localPosition(", "positions["], length: 160, in: file.text).filter { _, window in
                !window.contains("progress-fence:")
                    && CodeReader.count(#"\.last(?:$|[^A-Za-z])"#, in: CodeReader.withoutWhitespace(window)) > 0
            }
            return thresholds + lastValues.map { "line \($0.line): the last value as the moment" }
        }

        @Test("whether a title was heard is decided in one place")
        func playedDecisionIsNotReimplemented() throws {
            func rule(_ file: TreeFile) -> [String] { file.name == "ProgressMark.swift" ? [] : Self.ownPlayedRules(file) }
            try Fence.eachFile(Tree.shared.sources(), offenders: [
                "isFinished: dur > 0 && position >= dur - 1",
                "return entry.position >= marked - 1 ? .played : .unplayed",
                "if entry.position >= entry.feedDuration - 1 { return .played }",
                "let done = fraction >= 0.9999",
                "let localTs = snapshot.positions[eqId]?.last ?? 0",
                "let ts = defaults.array(forKey: AppStorageKeys.localPosition(id))?.last",
                "let ts = (d.array(forKey: AppStorageKeys.localPosition(guid)) as? [Double])?\n    .last ?? now",
            ].map { Self.planted($0) }, rule: rule)
            for passes in [
                "let finished = ProgressMark.reachedEnd(position: p, duration: d)",
                "static let x = 0.9999   // progress-fence: the one home",
                "let ts = ProgressMark.timestamp(snapshot.positions[eqId]) ?? 0",
                "let name = AppStorageKeys.localPosition(id); let x = url.lastPathComponent",
            ] {
                #expect(rule(Self.planted(passes)).isEmpty, "\(passes)")
            }
        }

        // MARK: The keys of the stands

        static let stocksOfTheStands: Set<String> = ["ListeningStore.swift", "AppStorageKeys.swift"]

        /// Every access to the key of a stand: by the key itself, or through
        /// a name of this file that holds one.
        static func keyAccesses(_ file: TreeFile, operations: String = "array|object|set|removeObject") -> Int {
            let text = file.text
            guard text.contains("localPosition") || text.contains("flushedPosition") else { return 0 }
            let key = #"AppStorageKeys\.(?:localPosition|flushedPosition)\("#
            let names = Set(CodeReader.groups(#"\b(?:let|var)\s+(\w+)\s*=\s*"# + key, in: text).map { $0[1] }).sorted()
            let access = "(?:\(operations))" + #"\([^()]*forKey:\s*"#
            return CodeReader.count(access + key, in: text)
                + (names.isEmpty ? 0 : CodeReader.count(access + "(?:" + names.joined(separator: "|") + #")\b"#, in: text))
        }

        /// Whoever builds a key hands it on, and no reader of one file sees
        /// that; so outside its home nobody builds one.
        @Test("nobody builds or touches the key of a stand outside its home")
        func theKeysHaveOneHome() throws {
            func rule(_ file: TreeFile) -> [String] {
                if stocksOfTheStands.contains(file.name) { return [] }
                let built = ["AppStorageKeys.localPosition(", "AppStorageKeys.flushedPosition("]
                    .reduce(0) { $0 + CodeReader.occurrences(of: $1, in: CodeReader.bare(file)) }
                let touched = Self.keyAccesses(file)
                return (built > 0 ? ["builds a key \(built) times"] : []) + (touched > 0 ? ["touches a key \(touched) times"] : [])
            }
            let stocksOfTheStands = Self.stocksOfTheStands
            try Fence.eachFile(Tree.shared.sources(), offenders: [
                "var localPositionKey: String? {\n    item.map { AppStorageKeys.localPosition($0.id) }\n}",
                "let key = AppStorageKeys.flushedPosition(item.id)",
                "let saved = d.array(\n    forKey: AppStorageKeys.localPosition(item.id)) as? [Double]",
            ].map { Self.planted($0) }, rule: rule)
            for passes in ["ListeningStore.mark(item.id)", "ListeningStore.backup(item.id, in: defaults)", "ListeningStore.hasStand(guid, in: defaults)"] {
                #expect(rule(Self.planted(passes)).isEmpty, "\(passes)")
            }
        }

        @Test("the reader of the accesses follows a name that holds a key, and knows the question whether one exists")
        func theReaderFollowsANamedKey() {
            #expect(Self.keyAccesses(Self.planted("""
            let oldKey = AppStorageKeys.localPosition(old)
            guard let value = d.array(forKey: oldKey) else { return nil }
            d.removeObject(forKey: oldKey)
            """)) == 2)
            #expect(Self.keyAccesses(Self.planted("defaults.object(forKey: AppStorageKeys.localPosition(guid)) == nil")) == 1)
        }

        /// A stand is replaced by a newer one, never removed by a sync: that
        /// is how a title began at zero. Here the file of the keys counts too.
        @Test("no path removes a stand outside its home")
        func noPathRemovesAListeningState() throws {
            try Fence.eachFile(Tree.shared.sources(), offenders: [
                Self.planted("UserDefaults.standard.removeObject(forKey: AppStorageKeys.localPosition(id))"),
                Self.planted("d.removeObject(\n    forKey: AppStorageKeys.flushedPosition(item.id))", name: "AppStorageKeys.swift"),
            ]) { file in
                file.name != "ListeningStore.swift" && Self.keyAccesses(file, operations: "removeObject") > 0 ? ["removes a stand"] : []
            }
        }

        // MARK: Holdings with one rule

        /// What gpodder sees of the subscriptions is one rule in two halves;
        /// a filter of one's own once carried only one of them.
        @Test("which subscriptions gpodder sees is filtered in one place")
        func gpodderVisibilityRuleIsNotCopied() throws {
            let openers = [".filter", ".first(where:", ".contains(where:", ".compactMap", ".allSatisfy"]
            try Fence.eachFile(Tree.shared.sources(), offenders: [
                "let byNorm = Dictionary(subs.shows\n    .filter { !PodcastSubscriptions.isTokenFeedURL($0.feedURL) }\n    .map { ($0.feedURL, $0) })",
                ".filter { !PodcastSubscriptions.isTokenFeedURL($0.feedURL) && $0.origin == nil }",
                "shows.contains(where: {\n    PodcastSubscriptions.isTokenFeedURL($0.feedURL) })",
            ].map { Self.planted($0) }) { file in
                guard file.name != "GPodderVisibleSubscriptions.swift", file.text.contains("isTokenFeedURL") else { return [] }
                return Self.windows(openers, length: 240, in: file.text).filter { $0.window.contains("isTokenFeedURL") }.map { "line \($0.line)" }
            }
        }

        /// A row of picks shows few titles, so each is asked whether it is
        /// still there; whole pages stay without the question. The second,
        /// wider cut for the tab comes from a probed fetch.
        @Test("a row of picks takes its titles through the one way that asks for them")
        func previewPicksComeFromTheProbedEntryPoint() throws {
            func rule(_ file: TreeFile) -> [String] {
                CodeReader.matches(#"rows\.\w+=docs\.compactMap\{(?:provider|FreeCatalogProvider\.shared)\.remember\(popular:"#, in: CodeReader.bare(file))
                    .filter { !$0.hasPrefix("rows.tabBooks=") }
            }
            try Fence.eachFile(Tree.shared.sources(), offenders: [
                "rows.netlabels = docs.compactMap { provider.remember(popular: $0) }",
                "rows.classical = docs\n    .compactMap { FreeCatalogProvider.shared.remember(popular: $0) }",
            ].map { Self.planted($0) }, rule: rule)
            for passes in ["rows.netlabels = await Self.picks(docs, cap: 6, provider: provider)",
                           "rows.tabBooks = docs.compactMap { provider.remember(popular: $0) }"] {
                #expect(rule(Self.planted(passes)).isEmpty, "\(passes)")
            }
            // The rows the pages show first: every filling of one goes that way.
            let loader = try Tree.shared.file("Sources/ViewModels/FreeCatalogLoader.swift")
            let unasked = "= CatalogCoverRule.browsable(docs.compactMap { provider.remember(popular: $0) }, register: provider)"
            Fence.eachFile([loader], offenders: Self.previewRows.flatMap { row in
                [loader.replacing("rows.\(row) = await Self.picks(", with: "rows.\(row) \(unasked) // ("),
                 loader.appending("\nrows.\(row) \(unasked)\n")]
            }) { file in
                Self.previewRows.filter { row in
                    let asked = CodeReader.occurrences(of: "rows.\(row) = await Self.picks(", in: file.squeezed)
                    return asked == 0 || asked != CodeReader.occurrences(of: "rows.\(row) = ", in: file.squeezed)
                }.map { "\($0) is filled without the question" }
            }
        }

        static let previewRows = ["discoverBooks", "classical", "netlabels"]

        /// The body of every function with this head, up to its own brace.
        static func bodies(of head: String, in text: String) -> [String] {
            var out: [String] = []
            var search = text.startIndex
            while let hit = text.range(of: head, range: search..<text.endIndex) {
                search = hit.upperBound
                guard let open = text.range(of: "{", range: hit.upperBound..<text.endIndex) else { break }
                var depth = 0
                for position in text[open.lowerBound...].indices {
                    if text[position] == "{" { depth += 1 }
                    if text[position] == "}" { depth -= 1 }
                    if depth == 0 {
                        out.append(String(text[open.upperBound..<position]))
                        search = position
                        break
                    }
                }
            }
            return out
        }

        /// The same resolution serves a check of the server, the sync and
        /// the return after a start; a play booked there counts starts.
        @Test("a provider that resolves a title books no play")
        func resolvingNeverCounts() throws {
            func bookings(_ file: TreeFile) -> Int {
                guard file.text.contains("func fetchItemDetail(") else { return 0 }
                return Self.bodies(of: "func fetchItemDetail(", in: file.text).reduce(0) { total, body in
                    total + ["recordPlay", "recordRecent", "notePlaybackStarted"].reduce(0) { $0 + CodeReader.occurrences(of: $1, in: body) }
                }
            }
            let head = "func fetchItemDetail(itemId: String) async throws -> LibraryItemDetail {\n"
            let beside = "}\n\nfunc notePlaybackStarted(itemId: String) {\n    RadioStore.recordPlay(station)\n}"
            let booked = Self.planted(head + "    RadioStore.recordRecent(station)\n    RadioStore.recordPlay(station)\n" + beside)
            try Fence.eachFile(Tree.shared.sources(), offenders: [booked]) { bookings($0) > 0 ? ["books \(bookings($0)) plays"] : [] }
            #expect(bookings(booked) == 2, "the booking beside the function was counted with it")
            #expect(bookings(Self.planted(head + "    return LibraryItemDetail(id: station.id)\n" + beside)) == 0)
        }

        @Test("a source answers with the set of its media types, never with one")
        func providersAnswerWithASet() throws {
            try Fence.eachFile(Tree.shared.sources(), offenders: [Self.planted("    var mediaType: MediaType { .radio }")]) { file in
                file.text.contains("var mediaType: MediaType {") ? ["answers with one type"] : []
            }
        }

        // MARK: Stored types

        /// The types a file decodes from its own store: the bytes come from
        /// the disk, the defaults or the app group. A decode of an answer of
        /// the network is left out, its failure shows and loses nothing. A
        /// pure reader counts when a call of it in the file reads a store.
        static func storedTypes(_ file: TreeFile) -> [String] {
            guard file.text.contains("decode(") || file.text.contains("AppGroupFile.read") else { return [] }
            let lines = file.code.components(separatedBy: "\n")
            let stores = ["Data(contentsOf", ".data(forKey", "UserDefaults", "NSUbiquitousKeyValueStore", "containerURL"]
            func readsAStore(around index: Int) -> Bool {
                lines[max(0, index - 6)...min(lines.count - 1, index + 1)].contains { line in stores.contains(where: line.contains) }
            }
            func name(_ rest: Substring) -> String { String(rest.prefix { $0.isLetter || $0.isNumber || $0 == "_" }) }
            func isAType(_ name: String) -> Bool { name.first?.isUppercase == true }
            func isCalledOverAStore(_ index: Int) -> Bool {
                guard let head = lines[...index].lastIndex(where: { $0.contains("func ") }),
                      let start = lines[head].range(of: "func ") else { return false }
                let function = name(lines[head][start.upperBound...])
                return !function.isEmpty && lines.indices.contains { other in
                    other != head && lines[other].contains(function + "(") && !lines[other].contains("func \(function)(") && readsAStore(around: other)
                }
            }
            var out: [String] = []
            for (index, line) in lines.enumerated() {
                for door in ["AppGroupFile.readFile(", "AppGroupFile.read("] {
                    if let hit = line.range(of: door), isAType(name(line[hit.upperBound...])) { out.append(name(line[hit.upperBound...])) }
                }
                guard let hit = line.range(of: "decode(") else { continue }
                let type = name(line[hit.upperBound...].drop { $0 == "[" || $0 == " " })
                if isAType(type), readsAStore(around: index) || isCalledOverAStore(index) { out.append(type) }
            }
            return out
        }

        /// A new field of a stored type is a move of old data that can cost a
        /// history without an error, so a new type is noticed: it brings a
        /// decoder that reads a missing key and a witness on its old form.
        static let storedTypeCount = 13

        @Test("the stored types are counted, so a new one is a decision")
        func persistedTypesAreKnown() throws {
            let offender = Self.planted("let kept = try? JSONDecoder().decode([NewlyStored].self, from: Data(contentsOf: url))")
            try Fence.wholeSet(Tree.shared.sources(), offenders: [offender]) { files in
                let found = Set(files.flatMap(Self.storedTypes))
                return StockDrift.total(found.count, stock: Self.storedTypeCount).map { ["\($0): \(found.sorted())"] } ?? []
            }
        }

        @Test("the reader of the stored types tells a store from an answer of the network")
        func theReaderSeparatesStoreFromNetwork() {
            func types(_ text: String) -> [String] { Self.storedTypes(Self.planted(text)) }
            #expect(types("guard let data = try? Data(contentsOf: fileURL),\n      let d = try? JSONDecoder().decode([Entry].self, from: data) else { return }") == ["Entry"])
            #expect(types("guard let data = UserDefaults.standard.data(forKey: opsKey),\n      let ops = try? JSONDecoder().decode([Operation].self, from: data) else { return [] }") == ["Operation"])
            #expect(types("let (data, _) = try await URLSession.shared.data(from: url)\nlet r = try JSONDecoder().decode(SearchResponse.self, from: data)").isEmpty)
            #expect(types("/// Unlike the file (`Data(contentsOf:)`), this is the server's answer.\nlet r = try JSONDecoder().decode(SearchResponse.self, from: data)").isEmpty)
            #expect(types("""
            static func read(data: Data?) -> Read {
                guard let data else { return .absent }
                return .rows(try JSONDecoder().decode(ContinueRows.self, from: data))
            }
            static func other() {}
            static func more() {}
            static func readFile() -> Read {
                guard let url else { return .absent }
                return read(data: try Data(contentsOf: url))
            }
            """) == ["ContinueRows"], "the pure reader fell out of the count")
        }
    }
}
