// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// The rules the tests of the app keep: a test reads only state it set
    /// itself, waits for events, says what it needs, and fails instead of
    /// returning in silence.
    @Suite struct TestCodeFenceTests {
        static let folders = ["MaerTests", "MaerUITests"]
        private static func tests() throws -> [TreeFile] { try Tree.shared.files(in: folders) }
        private static func planted(_ text: String, name: String = "XTests.swift", in folder: String = "MaerTests") -> TreeFile {
            TreeFile(path: "\(folder)/\(name)", text: text)
        }

        // MARK: Calls

        /// Each call of a name outside comments and strings, with the text of
        /// its arguments over as many lines as they take. A longer name that
        /// ends in this one is another function.
        static func calls(of name: String, in file: TreeFile) -> [(line: Int, arguments: String)] {
            guard file.text.contains(name + "(") else { return [] }
            let lines = file.lines.map { $0.trimmingCharacters(in: .whitespaces).hasPrefix("//") ? "" : $0 }
            var found: [(line: Int, arguments: String)] = []
            for (index, line) in lines.enumerated() {
                var search = line.startIndex
                while let hit = line.range(of: name + "(", range: search..<line.endIndex) {
                    search = hit.upperBound
                    let before = line[..<hit.lowerBound]
                    if CodeReader.endsInAString(before) || before.last.map({ $0.isLetter || $0.isNumber }) == true { continue }
                    var depth = 1
                    var arguments = ""
                    reading: for text in [line[hit.upperBound...]] + lines[(index + 1)...].map({ $0[...] }) {
                        for character in text {
                            if character == "(" { depth += 1 }
                            if character == ")" { depth -= 1 }
                            if depth == 0 { break reading }
                            arguments.append(character)
                        }
                        arguments.append("\n")
                    }
                    found.append((line: index + 1, arguments: arguments))
                }
            }
            return found
        }

        private static func callsWithout(_ label: String, of names: [String], in file: TreeFile) -> [String] {
            names.flatMap { name in calls(of: name, in: file).filter { !$0.arguments.contains(label) }.map { "line \($0.line): \(name)" } }
        }

        /// A call without its own store answers from what an earlier run left
        /// on the simulator, or writes into the statistics of a person.
        /// STOCK WITHOUT SINGLE REASONS: the file named for the access proves what
        /// the default is, the one for the servers reads those of its own settings on purpose.
        static let ownState: [(label: String, names: [String], stock: [String: Int])] = [
            ("access:", ["staysHome", "homeReason", "premiumAnswer", "isPremiumFeed"], ["WitnessStateFenceTests.swift": 5]),
            ("ownHosts:", ["staysHome", "homeReason", "historyAdditions"], ["FeedAddressStaysHomeTests.swift": 1]),
            ("database:", ["LibraryViewModel"], [:]),
        ]

        @Test("a test hands in the access, the servers and the database it asks", arguments: [0, 1, 2])
        func aTestBringsItsOwnState(row: Int) throws {
            let (label, names, stock) = Self.ownState[row]
            try Fence.wholeSet(Self.tests(), offenders: names.map { Self.planted("let x = \($0)(\n    feed,\n    y: f(1))") }) { files in
                StockDrift.findings(counts: CodeReader.counts(files) { $0.name == "WitnessState.swift" ? 0 : Self.callsWithout(label, of: names, in: $0).count }, stock: stock)
            }
            for name in names {
                for passes in ["let x = \(name)(feed,\n    \(label) own)", "// \(name)(feed)", "let s = \"\(name)(feed)\"", "let x = other\(name)(feed)"] {
                    #expect(Self.callsWithout(label, of: [name], in: Self.planted(passes)).isEmpty, "\(passes)")
                }
            }
        }

        /// Whoever resolves a conflict of the subscriptions hands in the
        /// shelf the resolution rests on.
        @Test("a test resolves a conflict on a shelf of its own")
        func theConflictWitnessHasItsOwnRest() throws {
            // Without an account nothing is resolved: the case reads the sentence.
            let withoutAccount = ["SchemelessAddressTests.swift": 1]
            try Fence.wholeSet(Self.tests(), offenders: [Self.planted("await subs.applyConflictResolution(choice, now: now)")]) { files in
                StockDrift.findings(counts: CodeReader.counts(files) { Self.callsWithout("rest:", of: ["applyConflictResolution"], in: $0).count }, stock: withoutAccount)
            }
        }

        static let appStatisticsStock: [String: (count: Int, reason: String)] = [
            "WitnessStateFenceTests.swift": (1, "one case builds the app's player to prove that it counts into the app's statistics; it plays nothing"),
        ]

        @Test("a test builds a player on statistics of its own")
        func playersBringTheirStatistics() throws {
            try Fence.wholeSet(Self.tests(), offenders: [Self.planted("let p = PlayerViewModel(provider: MockProvider(), isOnline: { true })")]) { files in
                let counts = CodeReader.counts(files) { file in
                    file.name == "WitnessState.swift" ? 0 : Self.callsWithout("stats:", of: ["PlayerViewModel"], in: file).count
                }
                return StockDrift.findings(counts: counts, stock: Self.appStatisticsStock.mapValues(\.count))
            }
        }

        /// The coordinator comes from its rig, the travelling stands from a
        /// runner of the test's own, and nobody asks an earlier run to have
        /// left nothing: a test clears what it needs absent.
        @Test("no test reaches the app's own state")
        func noTestReachesTheAppsState() throws {
            let stored = ["UserDefaults.standard", "MaerSyncAccess.stored()", "KeychainStore."]
            let makers = ["WitnessState.swift", "WitnessStateFenceTests.swift", "OwnStores.swift", "StandCarrierTests.swift"]
            try Fence.eachFile(Self.tests(), offenders: [
                "let c = PlayerCoordinator(provider: p)", "await PodcastCloudSync.shared.start()",
                "try #require(UserDefaults.standard.string(forKey: k) == nil)", "#require(KeychainStore.read(k) == nil)",
            ].map { Self.planted($0) } + makers.map {
                Self.planted("try #require(MaerSyncAccess.stored() == nil)", name: $0)
            }) { file in
                // The stores of a case make the app's objects before it, and one
                // case asks what the app's runner sent; neither starts it. That
                // state is absent they may not ask either.
                let makes = makers.contains(file.name)
                return CodeReader.codeLines(file).flatMap { number, line -> [String] in
                    func names(_ token: String) -> Bool { line.range(of: token).map { !CodeReader.endsInAString(line[..<$0.lowerBound]) } ?? false }
                    return allOf(
                        (!makes && names("PlayerCoordinator(") ? ["line \(number): a coordinator past its rig"] : []),
                        (!makes && names("PodcastCloudSync.shared") ? ["line \(number): the app's runner of the stands"] : []),
                        (line.contains("#require(") && line.contains("== nil") && stored.contains(where: line.contains) ? ["line \(number): requires stored state to be absent"] : []))
                }
            }
        }

        // MARK: Tracks

        /// Dead addresses no player is handed, per file.
        static let deadStock: [String: (count: Int, reason: String)] = [
            "ArtworkVerdictTests.swift": (11, "covers the image loader cannot fetch"),
            "AuthSessionTests.swift": (1, "a server the client cannot reach"),
            "CatalogLoaderWitnessTests.swift": (1, "the cover of a row"),
            "CustomHeadersTests.swift": (1, "an address without a host, which gets no header"),
            "DownloadEndsTests.swift": (3, "downloads held or marked as they stand; no player gets one"),
            "DownloadLeavesWithServerTests.swift": (1, "a download task that is held and never begun"),
            "ErrorLogRestTests.swift": (1, "an address whose name and secret the log leaves out"),
            "FeedAccessUnknownTests.swift": (1, "a feed that is not asked"),
            "IdFormHoldTests.swift": (1, "a music server that never answers its form"),
            "MusicSignInUnreadTests.swift": (1, "the address of a music server"),
            "SocketLaneTimeoutTests.swift": (1, "the address of a socket"),
        ]

        /// A track that cannot play says so some milliseconds after the load,
        /// at any moment of the case, and takes the playing state with it. A
        /// case without need of a sound takes `HeldTrack`, one that wants the
        /// failure `DeadTrack`; both lie beside the stand-ins.
        @Test("a test file names no dead address of its own")
        func noTestFileNamesADeadTrack() throws {
            func dead(_ file: TreeFile) -> Int {
                guard !file.path.hasPrefix("MaerTests/StandIns/") else { return 0 }
                return CodeReader.codeLines(file).count { CodeReader.count(#""/dev/null"|/no-such-file|(127\.0\.0\.1|localhost):[0-9]{1,3}(?![0-9])"#, in: $0.line) > 0 }
            }
            try Fence.wholeSet(Self.tests(), offenders: [
                Self.planted("let server = CutOffServer(file: \"/dev/null\", position: 5)"),
                Self.planted("let server = CutOffServer(file: \"/no-such-file.wav\", position: 5)"),
                Self.planted("URL(string: \"http://127.0.0.1:1/\\(path)\")"),
                Self.planted("let track = \"http://localhost:9/a.mp3\""),
                Self.planted("let track = \"http://127.0.0.1:9\""),
            ]) { StockDrift.findings(counts: CodeReader.counts($0, dead), stock: Self.deadStock.mapValues(\.count)) }
            for passes in ["// \"/dev/null\"", "let a = \"http://127.0.0.1:13378\"", "let a = \"http://127.0.0.1:\\(host.port)/a\"", "file: DeadTrack.file"] {
                #expect(dead(Self.planted(passes)) == 0, "\(passes)")
            }
            #expect(dead(Self.planted("let a = \"/dev/null\"", in: "MaerTests/StandIns")) == 0)
        }

        /// In files whose cases load a title: the lines that name a source of
        /// the app, whose tracks lie at a host of the world, or an address
        /// there. Per file, with what the player gets instead.
        static let outsideStock: [String: (count: Int, reason: String)] = [
            "CatalogStandsTests.swift": (8, "answers of the catalogue that a case decodes and asks about; the tapped title comes from the stand-in provider"),
            "FailedLoadTests.swift": (2, "the address of www is set after the load and only asked about"),
            "FeedAccessUnknownTests.swift": (1, "asked for a sign-in, no player gets it"),
            "FlawsFromThreeEightTests.swift": (2, "two music servers asked for a cover's address, no player gets them"),
            "GutenbergFirstSoundTests.swift": (6, "the works a player loads lie at the held host (OnThisMachine asks it); the names of the record's format and the one record of a real address are only read"),
            "GutenbergPlaceTests.swift": (1, "every part lies at the held host (OnThisMachine asks it)"),
            "JellyfinStreamAccessTests.swift": (1, "a music server on the loopback, its songs are streamed from there"),
            "LocalProviderTests.swift": (2, "a library of the case, its one file lies in the folder of the case"),
            "MusopenComposerTests.swift": (1, "its one track is the held one (OnThisMachine asks it)"),
            "RestoreAsksFirstTests.swift": (1, "a source of server episodes over the loopback server, asked for a moment; no player gets it"),
            "ResumeTargetTests.swift": (1, "a link that is only read"),
            "ScrobbleKeepTests.swift": (1, "a music server on the loopback, no player gets a song of it"),
            "SourceOutageTests.swift": (8, "addresses the rule of the mirror is asked for; the player's track is a file before it is built again"),
            "TrackFileSizeTests.swift": (8, "what the sources say of themselves, no player gets one"),
        ]

        static func namesTheOutside(_ file: TreeFile) -> Int {
            let lines = CodeReader.codeLines(file).map(\.line)
            guard !file.path.hasPrefix("MaerTests/StandIns/"),
                  lines.contains(where: { $0.contains(".load(item:") || $0.contains(".open(item:") }) else { return 0 }
            return lines.count { line in
                CodeReader.count(#"(FreeCatalog|Radio|Subsonic|Jellyfin|ABSPodcast|RSS|Local)Provider(\.shared|\()"#, in: line) > 0
                    || CodeReader.count(#"https?://(?!127\.0\.0\.1|localhost|["\\]|[^/"]*(example|invalid|test))"#, in: line) > 0
            }
        }

        /// A request of the player to a host that answers no more stands for
        /// minutes, and meanwhile the process loads nothing, no local file
        /// either: a case far from it turns red.
        @Test("a case that loads a title hands the player nothing that lies outside this machine")
        func noPlayerLoadsFromOutside() throws {
            try Fence.wholeSet(Self.tests(), offenders: [
                Self.planted("let p = FreeCatalogProvider(ablage: a)\nawait model.load(item: d)"),
                Self.planted("let c = CoordinatorRig.make(provider: RadioProvider.shared)\nawait c.open(item: t)"),
                Self.planted("let track = \"https://www.gutenberg.org/files/1/mp3/1-000.mp3\"\nawait model.load(item: d)"),
            ]) { StockDrift.findings(counts: CodeReader.counts($0, Self.namesTheOutside), stock: Self.outsideStock.mapValues(\.count)) }
            for passes in ["let p = FreeCatalogProvider(ablage: a)", "// https://www.gutenberg.org/a.mp3\nawait model.load(item: d)",
                           "let a = \"https://covers.example/a.jpg\"\nawait model.load(item: d)",
                           "let a = \"http://127.0.0.1:\\(host.port)/a\"\nawait model.load(item: d)",
                           "let a = \"http://\\(host)/a\"\nawait model.load(item: d)"] {
                #expect(Self.namesTheOutside(Self.planted(passes)) == 0, "\(passes)")
            }
        }

        /// A server of the tests that takes connections and does not hold them
        /// by `OpenConnections`, or never ends them.
        static func leavesConnectionsOpen(_ file: TreeFile) -> Bool {
            let code = CodeReader.codeLines(file).map(\.line).joined(separator: "\n")
            guard CodeReader.count(#"newConnectionHandler = \{"#, in: code) > 0 else { return false }
            return !(code.contains(".hold(connection)") && code.contains(".end()"))
        }

        /// A connection that arrives while its server stops is nobody's: some
        /// thirty of them, and the process loads nothing for minutes.
        @Test("a server of the tests holds every connection it takes and ends it with itself")
        func noServerLeavesAConnectionOpen() throws {
            try Fence.wholeSet(Self.tests(), offenders: [
                Self.planted("listener.newConnectionHandler = { connection in connection.start(queue: .global()) }\nlistener.cancel()"),
                Self.planted("listener.newConnectionHandler = { connection in open.hold(connection) }\nlistener.cancel()"),
            ]) { $0.filter(Self.leavesConnectionsOpen).map(\.path) }
            #expect(!Self.leavesConnectionsOpen(Self.planted("listener.newConnectionHandler = { connection in open.hold(connection) }\nopen.end()")))
        }

        // MARK: Waiting

        /// The waits of the tests per file: P asks with a limit, L is a delay
        /// a stand-in plants, T is time the code measures, F is a fixed wait,
        /// F? one for something that has no event.
        static let waitStock: [String: (count: Int, reason: String)] = [
                "AbsCoverFormsTests.swift": (1, "justified 1"),
                "ArtworkVerdictTests.swift": (1, "justified 1"),
                "AudioHereProbe.swift": (1, "P 1 (the state of the one item, asked with a limit)"),
                "BackgroundRefreshHandlerTests.swift": (1, "justified 1"),
                "CarPlayCostTests.swift": (1, "justified 1 (T: the sampling of the measurement)"),
                "CatalogAreaShuffleTests.swift": (1, "justified 1 (L: the planted delay of the draw)"),
                "CatalogLoaderWitnessTests.swift": (1, "justified 1 (L: the planted answer that never comes)"),
                "CoverFetchLeaveTests.swift": (1, "L 1 (the planted fetch)"),
                "CoverPeakMeasureTests.swift": (1, "justified 1"),
                "DeviceSwitchTests.swift": (1, "L 1 (the planted delay of a device)"),
                "DownloadSilenceTests.swift": (2, "justified 2"),
                "Eventually.swift": (1, "P 1 (the one shared polling with a limit, for what has no event)"),
                "FeedHost.swift": (2, "P 1 (settledCount up to the expected number), F? 1 with its reason in the code (no event for a request that does not come)"),
                "GlobalSearchTests.swift": (2, "L 2 (the planted source that never answers)"),
                "GutenbergFirstSoundTests.swift": (2, "justified 2"),
                "MaerUITests.swift": (3, "justified 3"),
                "MusicViewModelTests.swift": (1, "justified 1"),
                "OpenGenerationTests.swift": (1, "justified 1"),
                "OutwardItemRefTests.swift": (1, "justified 1"),
                "PlannedQueueTests.swift": (1, "P 1 (waitFor)"),
                "ProviderStateTests.swift": (1, "L 1 (a library that answers only when it is cancelled)"),
                "ResumeStandTests.swift": (2, "P 2"),
                "RowKeeperTests.swift": (1, "justified 1"),
                "ScrolledReturnJourney.swift": (1, "T 1 (the book is heard for a few seconds; no element says the seconds)"),
                "ServerConflictWordsTests.swift": (1, "justified 1"),
                "ServerHeaderStandIns.swift": (1, "P 1 (until, the asking with a limit)"),
                "ServerHeadersTests.swift": (8, "justified 8"),
                "ShownAndReportedTests.swift": (1, "justified 1"),
                "SignInStreamTests.swift": (2, "P 1 (waitFor), F? 1 with its reason in the code (a stopped AVPlayer does not say that nothing more comes)"),
                "SizingGateTests.swift": (2, "P 2 (until, the asking for the release)"),
                "StoppedStaysStoppedTests.swift": (1, "justified 1"),
                "StreamAccessTests.swift": (9, "P 1 (waitFor), L 1 (the held answer of the source), T 2 (the sampling of the shown place), F? 5 with its reason in the code (no event for a rebuild, a request or a move that does not come)"),
                "TaskWait.swift": (1, "P 1 (TaskWait.ends: the one limit of a wait for a task that may never end; the tests wait for events and limit only here)"),
                "TickWorkTests.swift": (2, "justified 2"),
                "TrackEndPublishTests.swift": (1, "justified 1"),
                "TrackFileSizeTests.swift": (2, "justified 2"),
                "TrackGapTests.swift": (1, "justified 1"),
                "WidgetLineTests.swift": (1, "justified 1"),
        ]

        static func waits(_ file: TreeFile) -> Int {
            guard file.text.contains("sleep(") else { return 0 }
            return CodeReader.codeLines(file).count { _, line in
                let places = ["Task.sleep(", "usleep(", "Thread.sleep("].compactMap { line.range(of: $0)?.lowerBound }
                return places.min().map { !CodeReader.endsInAString(line[..<$0]) } ?? false
            }
        }

        @Test("the waits of the tests stand at their stock, file by file, and only fall")
        func theWaitsStandAtTheirStock() throws {
            try Fence.wholeSet(Self.tests(), offenders: [Self.planted("        try await Task.sleep(for: .milliseconds(100))")]) {
                StockDrift.findings(counts: CodeReader.counts($0, Self.waits), stock: Self.waitStock.mapValues(\.count))
            }
            #expect(Self.waits(Self.planted("usleep(1000)\nThread.sleep(forTimeInterval: 1)")) == 2)
            #expect(Self.waits(Self.planted("// try await Task.sleep(for: .seconds(1))\n#expect(code.contains(\"Task.sleep(\"))")) == 0)
        }

        @Test("a wait for a task that may be missing requires the task, or says why it may be")
        func everyWaitRequiresItsTask() throws {
            let reason = "// may be nil:"
            try Fence.eachFile(Self.tests(), offenders: [Self.planted("func a() async {\n    await model.stopRound?.value\n}")]) { file in
                guard file.text.contains("?.value") else { return [] }
                return file.lines.indices.filter { index in
                    let line = file.lines[index].trimmingCharacters(in: .whitespaces)
                    return !line.hasPrefix("//") && CodeReader.count(#"\bawait\b.*\?\.value$"#, in: line) > 0
                        && !(index > 0 && file.lines[index - 1].contains(reason))
                }.map { "line \($0 + 1)" }
            }
        }

        // MARK: Silence

        static let silentStock: [String: (count: Int, reason: String)] = [
            "ABSServerSwitchTests.swift": (1, "puts the register of owners back, and there is none to put back"),
            "AccountFaultTests.swift": (1, "an observer that counts the removals of one server only"),
            "BrowseColumnTitleTests.swift": (1, "the wait before it records the issue itself"),
            "CatalogShelfRetryTests.swift": (2, "the wait before each records the issue itself"),
            "GoneTitleInQueueTests.swift": (1, "the end of the answers that name no other song; what they leave is asked above"),
            "FailedLoadTests.swift": (1, "a stand-in that renews its access only in the case that wants it"),
            "GutenbergColdTests.swift": (18, "each stands behind a wait that records the issue itself"),
            "JellyfinBooksSurfaceTests.swift": (2, "stand-ins that lay their late books, or begin the later round, only once"),
            "JellyfinNewAddressTests.swift": (1, "the end of the case with one address, asked above; the rest is one more address after it"),
            "MaerSyncLostDocumentTests.swift": (1, "a stand-in of the faster device, whose list of writes is used up"),
            "ResumeTargetTests.swift": (1, "a stand-in that holds only the first open"),
            "ServerJourneys.swift": (1, "a helper that skips when a server does not answer; without an address it leaves the failed sign-in standing"),
            "StandbyLiveRefreshTests.swift": (2, "the end of a change during or after the open, asked above; the rest is the first person coming back"),
            "StorageTwinsTests.swift": (1, "an observer that counts removals only"),
            "SyncQueueSwitchTests.swift": (3, "the end for the same user, asked above; the rest is the first user coming back"),
            "TitleHost.swift": (1, "puts the moment of the last title back, and there is none to put back"),
            "UserChoiceOwnerTests.swift": (1, "an observer that counts what is said on the main thread only"),
            "ViewWindow.swift": (2, "the end of the walk through a view; a wait before the other records the issue itself"),
        ]

        /// A case that returns when its ground is missing counts as passed.
        @Test("no case returns in silence when its ground is missing")
        func noWitnessReturnsSilently() throws {
            func silent(_ file: TreeFile) -> Int {
                guard file.text.contains("else { return }") else { return 0 }
                return file.lines.count { line in
                    guard line.contains("guard ") else { return false }
                    let trimmed = line.trimmingCharacters(in: .whitespaces)
                    return trimmed.hasPrefix("guard ") && trimmed.hasSuffix("else { return }")
                }
            }
            try Fence.wholeSet(TestCode.files(), offenders: [Self.planted("        guard names.isEmpty else { return }")]) {
                StockDrift.findings(counts: CodeReader.counts($0, silent), stock: Self.silentStock.mapValues(\.count))
            }
        }

        // MARK: Reading the tree

        static let walkStock: [String: (count: Int, reason: String)] = [
            "SourceTreeProbe.swift": (1, "the one walk itself"),
            "FeedAuthOwnerTests.swift": (1, "the folder of a test's own, not the tree"),
        ]

        /// A walk that comes back empty without a word would pass on a copy
        /// without the tree; the one walk says so.
        @Test("no test walks a folder past the one walk")
        func everyWalkGoesThroughTheOne() throws {
            let walk = "FileManager.default." + "enumerator("
            func walks(_ file: TreeFile) -> Int { CodeReader.codeLines(file).count { $0.line.contains(walk) } }
            try Fence.wholeSet(TestCode.files(), offenders: [Self.planted("let w = \(walk)at: folder)")]) {
                StockDrift.findings(counts: CodeReader.counts($0, walks), stock: Self.walkStock.mapValues(\.count))
            }
        }

        /// The walker answers /private/tmp where the root says /tmp, so a
        /// root cut off a path as text keeps the whole path.
        @Test("no test cuts the root off a path as text")
        func walkedPathsAreNamedByComponents() throws {
            func cuts(_ file: TreeFile) -> [String] {
                guard file.text.contains("replacingOccurrences") else { return [] }
                return CodeReader.matches(#"\.path\s*\.replacingOccurrences\(\s*of:(?:(?!with:)[\s\S])*?\.path"#, in: file.code)
            }
            try Fence.eachFile(Self.tests(), offenders: [
                "url.path.replacingOccurrences(of: root.path + \"/\", with: \"\")",
                "url.resolvingSymlinksInPath().path.replacingOccurrences(of: root.resolvingSymlinksInPath().path + \"/\", with: \"\")",
                "url.resolvingSymlinksInPath().path.replacingOccurrences(of: root.path + \"/\", with: \"\")",
                "url.path.replacingOccurrences(\n    of: root.path + \"/\", with: \"\")", "url.path.replacingOccurrences(of: root.path, with: \"\")",
            ].map { Self.planted($0) }, rule: cuts)
            for passes in ["name.replacingOccurrences(of: \"/\", with: \"_\")", "SourceTree.relativePath(of: url)"] {
                #expect(cuts(Self.planted(passes)).isEmpty, "\(passes)")
            }
        }

        // MARK: Fixtures

        static let answers = "MaerTests/Fixtures/ServerAnswers/", shared = "MaerTests/Fixtures/Shared/"

        /// Where each measured answer of a server came from. The files are
        /// kept byte for byte and cannot say it themselves.
        static let origins: [String: String] = [
                "abs/podcast_feed.json":
                    "Audiobookshelf 2.37 on the test server, the answer to POST api/podcasts/feed (APIClient.fetchPodcastFeed) for a synthetic feed",
                "commons/musopen_kinds.json":
                    "Wikimedia Commons API, eight files of the Musopen category by page id (one of each kind: Ogg with MP3, WAV, MP3 original, FLAC without MP3, Public Domain Mark, video, Ogg video, picture), metadata cut to the four fields the reader reads",
                "commons/musopen_category_page.json":
                    "Wikimedia Commons API, the first answer of Category:Musopen with two files and its continue token, metadata cut to the four fields the reader reads",
                "commons/musopen_composers.json":
                    "Wikimedia Commons API on 24.11.2026, a search in Category:Musopen for Traviata and for Unknown author, five files with the reader's fields and their categories: the uploader as artist, a hidden second Unknown author, the composer before a dash and before a comma, a title with a comma and no composer",
        ]

        @Test("every measured answer of a server names its origin and has a reader")
        func everyAnswerHasItsOriginAndAReader() throws {
            let files = Tree.shared.paths.filter { $0.hasPrefix(Self.answers) && !($0 as NSString).lastPathComponent.hasPrefix(".") }.map { TreeFile(path: $0, text: "") }
            func read(_ file: TreeFile) -> [String] {
                guard file.text.contains("ServerAnswers/") else { return [] }
                return CodeReader.groups(#"CorpusFixture\.data\(\s*"([^"]+)"\s*,\s*ext:\s*"([^"]+)"\s*,\s*subdirectory:\s*"ServerAnswers/([^"]+)"\s*\)"#, in: file.code)
                    .map { "\($0[3])/\($0[1]).\($0[2])" }
            }
            try Fence.wholeSet(Self.tests() + files, offenders: [
                TreeFile(path: Self.answers + "abs/unread.json", text: ""),
                Self.planted("CorpusFixture.data(\n  \"gone\", ext: \"xml\",\n  subdirectory: \"ServerAnswers/rss\")"),
            ]) { all in
                let there = Set(all.filter { $0.path.hasPrefix(Self.answers) }.map { String($0.path.dropFirst(Self.answers.count)) })
                let asked = Set(all.flatMap(read)), named = Set(Self.origins.keys)
                return there.symmetricDifference(named).sorted().map { "\($0): an answer without its origin, or an origin without its answer" }
                    + there.symmetricDifference(asked).sorted().map { "\($0): an answer nobody reads, or a reader without its answer" }
            }
            #expect(read(Self.planted("CorpusFixture.data(\"c\", ext: \"json\", subdirectory: \"Shared/abos\")")).isEmpty)
        }

        /// The first number with a fraction in a decoded value: the other
        /// app reads whole numbers alone.
        private static func holdsAFraction(_ value: Any) -> Bool {
            if let list = value as? [Any] { return list.contains(where: holdsAFraction) }
            if let object = value as? [String: Any] { return object.values.contains(where: holdsAFraction) }
            return (value as? NSNumber).map { $0.doubleValue != $0.doubleValue.rounded() } ?? false
        }

        private static func caseFindings(_ file: TreeFile) throws -> [String] {
            guard let top = try JSONSerialization.jsonObject(with: Data(file.text.utf8)) as? [String: Any],
                  let cases = top["cases"] as? [[String: Any]], !cases.isEmpty else { return ["no cases"] }
            let slugs = cases.map { $0["slug"] as? String ?? "" }
            let pin = top["pin"] as? String ?? ""
            return allOf(
                ((top["regel"] as? String ?? "").isEmpty ? ["no rule in the head"] : []),
                (pin.count == 8 && pin.allSatisfy(\.isHexDigit) ? [] : ["the pin is no short commit: \(pin)"]),
                ((top["form"] as? Int ?? 0) >= 1 ? [] : ["no form in the head"]),
                (slugs.contains("") || Set(slugs).count != slugs.count ? ["a case without a name of its own"] : []),
                (cases.allSatisfy { $0["expect"] != nil } ? [] : ["a case that expects nothing"]),
                (holdsAFraction(top) ? ["a number with a fraction"] : []))
        }

        @Test("a shared case file keeps the form both apps read, and a test asks for it")
        func everySharedFileKeepsTheForm() throws {
            let files = try Tree.shared.files(in: [String(Self.shared.dropLast())], extensions: ["json"])
            let first = try #require(files.first)
            let good = "{\"regel\": \"a\", \"pin\": \"0123abcd\", \"form\": 1, \"cases\": [{\"slug\": \"a\", \"expect\": 1}]}"
            func file(_ old: String, _ new: String) -> TreeFile { TreeFile(path: first.path, text: good.replacingOccurrences(of: old, with: new)) }
            #expect(try Self.caseFindings(file("", "")).isEmpty)
            try Fence.wholeSet(Self.tests() + files, offenders: [
                file("\"regel\": \"a\"", "\"regel\": \"\""), file("0123abcd", "main"), file("\"form\": 1", "\"form\": 0"), file("\"slug\": \"a\", ", ""),
                file("\"expect\": 1", "\"other\": 1"), file("\"expect\": 1", "\"expect\": 1.5"), file("{\"slug\": \"a\", \"expect\": 1}", ""),
                TreeFile(path: Self.shared + "abos/unread.json", text: good), Self.planted("SharedCases.cases(\"gone\", area: \"navidrome\")"),
            ]) { all in
                let cases = all.filter { $0.path.hasPrefix(Self.shared) }
                let there = Set(cases.map { String($0.path.dropFirst(Self.shared.count)) })
                let asked = Set(all.filter { $0.text.contains("SharedCases.cases(") }.flatMap { file in
                    CodeReader.groups(#"SharedCases\.cases\("([^"]+)"(?:, area: "([^"]+)")?\)"#, in: file.code).map { "\($0[2].isEmpty ? "abos" : $0[2])/\($0[1]).json" }
                })
                return try cases.flatMap { file in try Self.caseFindings(file).map { "\(file.name): \($0)" } }
                    + there.symmetricDifference(asked).sorted().map { "\($0): a file nobody asks for, or a test without its file" }
            }
        }

        // MARK: Journeys

        /// How many places start the app, per file. The journeys of the main
        /// file go through its one `launch`, which waits for the foreground.
        static let launchStock: [String: (count: Int, reason: String)] = [
            "MaerUITests.swift": (1, "the one shared start"),
            "ServerJourneys.swift": (1, "the start with a server's address of its own"),
            "OnRequestJourneys.swift": (2, "journeys on request, each with its own arguments"),
            "SourcesAllOffJourney.swift": (1, "one journey with every source off"),
            "RowLabelAccessibilityJourney.swift": (1, "one journey in the largest text size"),
            "SubsonicChoiceJourney.swift": (1, "one journey with a stand-in server"),
            "ListeningRowsJourneys.swift": (1, "the start of the listening rows"),
            "ScrolledReturnJourney.swift": (1, "one start per return, with nothing heard"),
        ]

        @Test("the journeys search, start and go back through their shared ways")
        func journeysUseTheSharedWays() throws {
            func journey(_ text: String) -> TreeFile { Self.planted(text, in: "MaerUITests") }
            let files = try Tree.shared.files(in: ["MaerUITests"])
            let main = try #require(files.first { $0.name == "MaerUITests.swift" })
            let opened = "app.buttons[\"open-settings\"].firstMatch.waitForExistence"
            try Fence.wholeSet(files, offenders: [
                journey("while !toggle.isHittable && swipes < 6 { app.swipeUp(); swipes += 1 }"),
                journey("while !album.exists && n < 4 {\n    app.swipeUp()\n    n += 1\n}"),
                journey("XCTAssertTrue(app.staticTexts[\"Seed Book One\"].waitForExistence(timeout: 20),\n    \"x\")"),
                journey("let app = XCUIApplication()\napp.launch()"),
                journey("app.navigationBars.buttons.element(boundBy: 0).tap()"),
                journey("private func backFromPage(_ app: XCUIApplication) {"),
                main.replacing(opened, with: "app.exists"),
            ]) { files in
                allOf(
                    files.flatMap { file -> [String] in
                        // The name of the book loses its spaces here as well.
                        let bare = CodeReader.bare(file)
                        return allOf(
                            (CodeReader.count(#"while!\w+(?:\.firstMatch)?\.(?:exists|isHittable)&&\w+<\d+\{app\.swipeUp\(\)"#, in: bare) > 0 ? ["\(file.name): a search of its own"] : []),
                            (bare.contains("staticTexts[\"SeedBookOne\"].waitForExistence") ? ["\(file.name): waits for a book that can lie below the fold"] : []),
                            (bare.contains("navigationBars.buttons.element(boundBy:") ? ["\(file.name): goes back by the first button of all bars"] : []))
                    } + StockDrift.findings(counts: CodeReader.counts(files) { CodeReader.occurrences(of: "XCUIApplication()", in: $0.code) },
                                            stock: Self.launchStock.mapValues(\.count)),
                    (files.reduce(0) { $0 + CodeReader.occurrences(of: "func backFromPage(", in: $1.code) } == 1 ? [] : ["the way back is not defined once"]),
                    (try files.at(main.path).text.contains(opened) ? [] : ["the shared start waits for nothing"]))
            }
        }
    }
}
