// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// Facts and doors with one owner: the identity of the app on the wire,
    /// the namespaces of the sources, the switches of the sources, the
    /// meaning of a status, the rows of the database, the singletons.
    @Suite struct OwnerFenceTests {
        private static func planted(_ text: String, name: String = "X.swift", in folder: String = "Sources") -> TreeFile {
            TreeFile(path: "\(folder)/\(name)", text: text)
        }

        // MARK: The identity of the app

        /// Whoever names the header sets a second identity; whoever applies
        /// it is a way to the outside and stands here.
        static let waysOut: Set<String> = ["HTTP.swift", "Retry.swift", "FileDownloader.swift"]

        @Test("the app is named in one place, and exactly the three ways out set the name")
        func oneOwnerThreeWays() throws {
            let owner = "AppUserAgent.swift"
            let sources = try Tree.shared.sources()
            let home = try #require(sources.first { $0.name == owner })
            try Fence.wholeSet(sources, offenders: [
                Self.planted("request.setValue(\"Maer/2.1 (+https://maer.fm)\", forHTTPHeaderField: h)"),
                Self.planted("request.setValue(a, forHTTPHeaderField: \"User-Agent\")"),
                Self.planted("AppUserAgent.applyIfMissing(to: &request)"),
                home.replacing("\"Maer/\\(", with: "\"Other/\\("),
            ]) { files in
                var found: [String] = []
                var setters: Set<String> = []
                for file in files where file.name != owner {
                    if CodeReader.count(#""Maer/[0-9]"#, in: file.text) > 0 { found.append("\(file.path): a version written by hand") }
                    if file.code.contains("\"User-Agent\"") { found.append("\(file.path): names the header") }
                    if file.code.contains("AppUserAgent.applyIfMissing(") { setters.insert(file.name) }
                }
                let definitions = files.filter { $0.name == owner }.reduce(0) { $0 + CodeReader.occurrences(of: "\"Maer/\\(", in: $1.text) }
                return found + setters.symmetricDifference(Self.waysOut).sorted().map { "\($0): no way out, or one that lost the name" }
                    + (definitions == 1 ? [] : ["the name is made \(definitions) times"])
            }
        }

        /// A media asset asks its server itself, past the ways out.
        static let localAssetStock: [String: (count: Int, reason: String)] = [
            "PlayerViewModel.swift": (1, "playback of a local file of a partly downloaded book, no network"),
            "LocalLibrary.swift": (2, "local files are read for their tags, no network"),
        ]

        @Test("a media asset that asks the network carries the name of the app, the local ones are counted")
        func assetsCarryItOrAreNamed() throws {
            let carried = "AVURLAssetHTTPUserAgentKey: AppUserAgent.value"
            try Fence.wholeSet(Tree.shared.sources(), offenders: [Self.planted("let asset = AVURLAsset(url: remote)")]) { files in
                let counts = CodeReader.counts(files) { file in
                    max(0, CodeReader.occurrences(of: "AVURLAsset(url:", in: file.code) - CodeReader.occurrences(of: carried, in: file.code))
                }
                let carrying = Set(files.filter { $0.code.contains("AVURLAsset(url:") && $0.code.contains(carried) }.map(\.name))
                return StockDrift.findings(counts: counts, stock: Self.localAssetStock.mapValues(\.count))
                    + carrying.symmetricDifference(["GutenbergWorks.swift", "PlayerViewModel.swift"]).sorted().map { "\($0): the assets of the network changed" }
            }
        }

        // MARK: The namespaces of the sources

        static let prefixes = ["rss:", "abspod:", "sub:", "jf:", "radio:", "local:", "lva:", "lv:", "gut:", "jam:"]

        /// The file that spells the namespaces, the router that maps them,
        /// the prefixes of the catalogs, and the fixtures of the UI tests.
        static let prefixHomes: Set<String> = ["ItemNamespace.swift", "AppSession.swift", "FreeCatalog.swift", "UITestSeed.swift"]

        /// What a provider may spell: its own namespace. A bridge names its
        /// second one.
        static let ownNamespaces: [String: Set<String>] = [
            "SubsonicProvider.swift": ["sub:"],
            "JellyfinProvider.swift": ["jf:"],
            "RSSProvider.swift": ["rss:"],
            "ABSPodcastProvider.swift": ["abspod:", "rss:"],
            "PodcastSubscriptions.swift": ["rss:"],
            "RadioProvider.swift": ["radio:"],
            "LocalProvider.swift": ["local:"],
            "FreeCatalogProvider.swift": ["lva:", "lv:", "gut:", "jam:"],
            "PlayQueue.swift": ["radio:"],
        ]

        /// Files that still build an id with the prefix as a literal, or name
        /// it in a table. Building an id belongs to `ItemNamespace`, as its
        /// spelling does; an entry goes when its builder moves there.
        // STOCK WITHOUT SINGLE REASONS: the one reason stands above.
        static let prefixStock: [String: Int] = [
            "AppShortcuts.swift": 1, "PodcastIdentity.swift": 2, "SharedLink.swift": 1,
            "SyncCarried.swift": 3, "UserChoiceSync.swift": 9, "APIClient.swift": 1, "CatalogStockFetch.swift": 2,
            "PodcastCloudSync.swift": 3, "PlayerCoordinator.swift": 1,
            "LocalFileRoot.swift": 1, "LocalLibrary.swift": 4,
        ]

        @Test("a namespace is spelled in one place; a provider spells only its own")
        func namespacesHaveOneHome() throws {
            func spelled(_ file: TreeFile) -> Int {
                if file.path.hasPrefix("Sources/Providers/") {
                    let own = Self.ownNamespaces[file.name] ?? []
                    return Self.prefixes.reduce(0) { $0 + (own.contains($1) ? 0 : CodeReader.occurrences(of: "\"\($1)", in: file.text)) }
                }
                if Self.prefixHomes.contains(file.name) { return 0 }
                return Self.prefixes.reduce(0) { $0 + CodeReader.occurrences(of: "\"\($1)", in: file.text) }
            }
            try Fence.wholeSet(Tree.shared.sources(), offenders: [
                Self.planted("if id.hasPrefix(\"rss:\") || id.hasPrefix(\"abspod:\") {", in: "Sources/Views"),
                Self.planted("case .music: return [\"sub:\", \"jf:\"]", in: "Sources/Models"),
                Self.planted("if id.hasPrefix(\"jf:\") {", in: "Sources/Providers"),
            ]) { StockDrift.findings(counts: CodeReader.counts($0, spelled), stock: Self.prefixStock) }
            #expect(spelled(Self.planted("if ItemNamespace.isPodcastEpisode(id) {")) == 0)
            #expect(spelled(Self.planted("case .music: return [\"sub:\", \"jf:\"]")) == 2, "a list spells its prefixes too")
        }

        // MARK: The switches of the sources

        /// The keys the two doors switch: every stored switch of the map, and
        /// in the settings the ones behind the toggle of a tab.
        static func doorKeys(map: String, settings: String, keys: String) -> Set<String> {
            func stored(_ text: String) -> [(key: String, variable: String)] {
                CodeReader.groups(#"@AppStorage\(AppStorageKeys\.(\w+)\)\s*(?:private\s+)?var\s+(\w+)"#, in: text).map { (key: $0[1], variable: $0[2]) }
            }
            let values = Dictionary(CodeReader.groups(#"static let (\w+) = "([^"]+)""#, in: keys).map { ($0[1], $0[2]) },
                                    uniquingKeysWith: { first, _ in first })
            let tabs = Set(CodeReader.groups(#"tabMasterToggle\([^)]*isOn:\s*\$(\w+)"#, in: settings).map { $0[1] })
            return Set((stored(map) + stored(settings).filter { tabs.contains($0.variable) }).compactMap { values[$0.key] })
        }

        /// A switch that travels and is missing from the list leaves the
        /// clients as they were until the next foreground; an entry no door
        /// switches says nothing.
        @Test("the list of the source switches is exactly what the two doors switch")
        func theListIsWhatTheDoorsSwitch() throws {
            let choices = try Tree.shared.file("Sources/Models/UserChoiceSync.swift")
            let map = try Tree.shared.file("Sources/Views/SourceMapCard.swift")
            let settings = try Tree.shared.file("Sources/Views/SettingsView.swift")
            let keys = try Tree.shared.file("Sources/Models/AppStorageKeys.swift")
            try Fence.wholeSet([choices, map, settings, keys], offenders: [
                choices.replacing("\"rssEnabled\", \"subsonicEnabled\"", with: "\"rssEnabled\""),
                choices.replacing("\"rssEnabled\", \"subsonicEnabled\"", with: "\"rssEnabled\", \"subsonicEnabled\", \"otherEnabled\""),
                map.replacing("@AppStorage(AppStorageKeys.", with: "@State(AppStorageKeys."),
                settings.replacing("tabMasterToggle(", with: "Toggle("),
            ]) { files in
                let text = try files.at(choices.path).text
                let body = text.components(separatedBy: "static let sourceSwitches: Set<String> = [").dropFirst().first?.components(separatedBy: "]").first ?? ""
                let list = Set(CodeReader.groups(#""([^"]+)""#, in: body).map { $0[1] })
                let doors = Self.doorKeys(map: try files.at(map.path).text, settings: try files.at(settings.path).text, keys: try files.at(keys.path).text)
                return allOf(
                    (doors.count >= 10 ? [] : ["the doors read as \(doors.sorted())"]),
                    doors.subtracting(list).sorted().map { "\($0): switched and not in the list" },
                    list.subtracting(doors).sorted().map { "\($0): in the list and switched by no door" })
            }
            let sample = "@AppStorage(AppStorageKeys.a) private var aTab = true\n@AppStorage(AppStorageKeys.b) private var other = 1\ntabMasterToggle(\"A\", isOn: $aTab)"
            #expect(Self.doorKeys(map: "", settings: sample, keys: "static let a = \"aKey\"\nstatic let b = \"bKey\"") == ["aKey"])
        }

        /// Whether a title plays from its id depends on its server being set
        /// up here. A fixed answer would play a title of no server, or none.
        /// `isConfigured` is the question a caller is handed; its default
        /// must be the state itself.
        @Test("whoever asks whether an id plays hands in the state of the server the id names")
        func theStateOfTheServerIsHandedIn() throws {
            func rule(_ file: TreeFile) -> [String] {
                guard file.text.contains("sourceConfigured:") else { return [] }
                let handed = "sourceConfigured: isConfigured("
                let own = "isConfigured: (String) -> Bool = { AppSession.shared.provider(for: $0).isAvailable }"
                let unheld = file.squeezed.contains(handed) && !file.squeezed.contains(own) ? ["the question handed in is not the state by default"] : []
                return unheld + CodeReader.codeLines(file).flatMap { number, line in
                    CodeReader.groups(#"\bsourceConfigured: (?!Bool\b|sourceConfigured\b|isConfigured\([\w.]+\)\))(?!(?:\w+\.)*provider\((?:for: )?[\w.]+\)\.isAvailable\))(.*)$"#, in: line)
                        .map { "line \(number): \($0[1])" }
                }
            }
            let session = try Tree.shared.file("Sources/AppSession.swift")
            let state = "sourceConfigured: provider(for: itemId).isAvailable)"
            #expect(session.squeezed.contains(state), "the session asks no more, and its offenders are none")
            try Fence.eachFile(Tree.shared.sources(), offenders: ["true)", "false)", "!provider(for: itemId).isAvailable)"].map {
                session.replacing(state, with: "sourceConfigured: " + $0)
            } + [Self.planted("func a(isConfigured: (String) -> Bool = { _ in true }) {\nask(id, sourceConfigured: isConfigured(entry.id))")], rule: rule)
            #expect(rule(Self.planted("func a(sourceConfigured: Bool) {\nask(id, sourceConfigured: sourceConfigured)\nb(id, sourceConfigured: router.provider(entry.id).isAvailable) else { return }")).isEmpty)
        }

        /// The line runs only in the app's own store, which no test builds;
        /// without it no subscription of another device arrives.
        @Test("the app's store of the subscriptions adopts what the account brings")
        func theAppAdoptsWhatTheAccountBrings() throws {
            let store = try Tree.shared.file("Sources/Providers/PodcastSubscriptions.swift")
            let adopts = "self?.adoptCloudSubscriptions(added: added, removed: removed)"
            let wired = "choiceSync.subscriptionAdopter = { [weak self] added, removed in \(adopts) }"
            Fence.eachFile([store], offenders: [
                store.replacing(adopts, with: ""), store.replacing(adopts, with: "// " + adopts), store.replacing("if isTheApp {", with: "if other {"),
            ]) { file in
                let app = file.squeezed.components(separatedBy: "if isTheApp {").dropFirst()
                return app.contains { $0.prefix(600).contains(wired) } ? [] : ["what the account brings is not adopted"]
            }
        }

        // MARK: The meaning of a status

        /// The files that ask the one rule for the meaning of a status, each
        /// with what the meaning decides there.
        static let meaningCallers: [String: String] = [
                "AccessGuard.swift": "a refusal by sign-in that comes back as a web page is a guard in front of the server, not the server",
                "BookmarkQueue.swift": "a delete the server answers with an absence is done: the bookmark is gone there",
                "FeedAdoptionPending.swift":"the feed's reason is read off the meaning (a pause is a server answer there)",
                "HeldPlays.swift": "whether a refusal of a play may be about its song alone, so the plays behind it still go",
                "HeldPlay.swift": "a failing host may have counted a play; after every other status it waits, and none says the song is gone",
                "SyncRules.swift": "a progress write refused for its content (an absence, or 403 apart from the access) is neither queued nor kept in the queue",
                "PodcastSubscriptions.swift": "a feed pull that survived the ladder is marked with the meaning, the number beside it",
                "GPodderClient.swift": "a refusal that survived the login retry gets its own sentence, every other answer keeps its number",
                "GPodderSync.swift": "a refusal of a device path may mean an unknown device and registers it again; a pause never does",
                "TokenRenewal.swift": "a renewal refused by sign-in marks the renewal token as refused; every other answer renews nothing and refuses nothing",
                "RadioLogoService.swift": "only an absence is a clean no for the logo chain; a refusal books nothing for 14 days",
                "RadioLogoLookup.swift": "the root of the host is asked after a refusal or an absence of the page, never after a pause or a failing host",
                "RadioBrowserClient.swift": "a pause that survived the ladder stops the walk over the mirrors, every other answer tries the next",
                "RadioArtworkService.swift": "only an absence is remembered as no cover for the session",
                "Artwork.swift": "only an absence is the one clean no for a picture; a refusal by sign-in asks a server's picture once more with the access, every other status leaves it unanswered",
                "ArtistPortraitService.swift": "only an absence is remembered as no portrait for the session",
                "FeedArtworkService.swift": "only an absence is booked as no image for 7 days",
                "FeedRefusal.swift": "a subscribed feed's refresh counts only what means sign in; every other answer says nothing about the access",
                "GutenbergWorks.swift": "only an absence is kept as no record of the work; a refusal, a pause or a server error keeps nothing",
                "PodcastTranscript.swift": "a document or an absence stands for the session as the transcript's answer; a failure is asked again",
                "ABSPlayedWriteRetry.swift": "a played mark stays queued on a sign-in problem, a pause or a failing host; an absence or another refusal answers the same every time",
                "FreeCatalog.swift": "only an absence marks a catalog item as gone, every other answer is no verdict; a page says absence and pause in their own sentences",
                "ABSPodcastProvider.swift": "a refused subscribe or episode download is worded by the meaning (sign in apart), the number goes to the log line",
                "DeadCatalogItems.swift": "an absence is a dead item; the body of a 200 is read on its own (a withdrawn item answers 200 with an error), any other answer is unknown",
                "SharedLinkOpener.swift": "a shared link's feed that means sign in says its sentence; every other answer opens the show",
                "SubsonicProvider.swift": "an absence, or a 501 the meaning has no word for, says the server keeps no bookmarks; every other answer says nothing about them",
        ]

        /// The files that read the number themselves, each with why the
        /// shared meaning would be wrong there.
        static let ownStatusReaders: [String: String] = [
                "ImageCache.swift": "a kept answer that is no picture says its number in the log line; the verdict on the picture is made elsewhere",
                "Retry.swift": "the ladder: 401 means one probe, 429 and 5xx mean wait; a meaning here would sit before the ladder",
                "JellyfinClient.swift": "403 is blockedHere, not the same as 401; the client's sentences are richer than the meaning",
                "JellyfinQuickConnect.swift": "404 is a Quick Connect code that is gone, a meaning the rule has no word for; every other status goes to the client's sentence",
                "APIClient.swift": "the probe reads 403 and 5xx as the proxy still coming up, and only a confirmed 401 logs out",
                "SubsonicClient.swift": "the errors ride in the body as API codes inside a 200; the status is not the meaning",
                "PinchflatClient.swift": "only 401 is read; an absent mesh-only server is a normal state, not a defect",
                "PocketCastsClient.swift": "the number travels to the callers, which keep their own sentences (loginRejected, changed)",
                "MaerSyncClient.swift": "the translation MaerSyncAnswer: 404 is not yet, 412 stale, 409 refused, 410 session ended, 503 with a sentence",
                "CatalogStockFetch.swift": "416 is the end of a range and 200 the whole file; both are meanings the rule has no word for",
                "FreeCatalogClients.swift": "a decode failure keeps the status as evidence, the dead-item ladder needs the body, a 429 must be measurable with Retry-After",
                "MusopenClient.swift": "a non-2xx answer of Commons travels with its number and Retry-After to the log line; the row and the page say only that the catalog could not be loaded",
                "PodcastRecommendationsStore.swift": "a HEAD probe reduced to a Bool that orders tiles; a transport failure keeps the tile usable",
                "FileDownloader.swift": "non-2xx bytes are not a track; there is no reader for a meaning on that path",
                "GPodderClient+Nextcloud.swift": "404 is the app that is missing there, 401 counts toward a lock-out and 429 is the lock-out; the rule has no word for any of them",
                "NextcloudLogin.swift": "404 is a sign-in nobody allowed yet, a meaning the rule has no word for",
                "NextcloudSignIn.swift": "404 is a server without a sign-in in the browser, and a 401 while giving an app password back says that it is gone",
                "HTTP.swift": "the page of a non-2xx answer is no file; its number travels to the caller as the error",
                "GutenbergRoute.swift": "only a 5xx of Gutenberg's www sends a request to its mirror; the meaning `server` would send a 400 too, and an absence stays a finding",
                "GutenbergMirror.swift": "hands the status of www to the mirror rule and keeps the mirror's answer only when it is a 2xx",
                "RadioLogoReport.swift": "the diagnosis label names the status on purpose, for the clipboard",
                "RadioProvider.swift": "only a 401 asks for the sign-in of a station; a 403 is a block that no sign-in lifts",
                "RadioView.swift": "the diagnosis probe hands the status to the label and books nothing",
                "Lyrics.swift": "a 404 of the open service is its no for one song, which the cache keeps; everything else but 200 is a failed outcome it refuses to remember",
                "HostCourtesyRule.swift": "429 and 503 both tell the whole host to rest; for the rule 503 is a failing server, here it is a pause",
                "HostCourtesy.swift": "any answer below 400 ends a host's rest; a range of the courtesy, not a meaning of a refusal",
                "ServerHeaders.swift": "any answer below 500 says a host is there while a stream's first byte is awaited, a 200 as well as a 401; and of the answers to HEAD only a 401 stands like that of GET, a 403 may be a proxy that takes GET alone; the meaning has no word for either",
                "PodcastFeedLiveness.swift": "the status a directory saw last, not an answer to us: 0 never reached and 400 up stuck are gone, which only orders a row",
                "MaerSyncFrame.swift": "a frame's status is checked to be a status at all (100 to 599) before the answer reads it",
                "MaerSyncSignIn.swift": "the sign-in probe of the service: 200 reached, 403 blocked on this network, the service's own sentences",
                "ABSSingleSignOn.swift": "the server's single sign-on answers with a redirect as its way on and with two texts of a 400 (Invalid redirect_uri, No session); each is a step of the flow the meaning has no word for",
        ]

        /// The lines that read a status: the word, a status number compared
        /// whatever the value is called, a range of them, or a switch case.
        static func statusSites(_ file: TreeFile) -> Int {
            CodeReader.codeLines(file).count { _, line in
                if line.contains("statusCode") { return true }
                guard line.contains("tatus") || line.contains("code") || line.contains("$0") || line.contains(").contains(") || line.hasPrefix("case") else { return false }
                return CodeReader.count(#"(?:\b\w*[sS]tatus\w*|\bcode|\$0)\s*(?:==|!=|>=|<=|>|<)\s*[1-5]\d\d\b|\(\s*[1-5]\d\d\s*\.\.[.<]\s*[1-5]\d\d\s*\)\.contains\(|^case\s+[1-5]\d\d\b"#, in: line) > 0
            }
        }

        static func statusFindings(_ files: [TreeFile]) -> [String] {
            var found: [String] = []
            let readers = files.filter { $0.name != "StatusMeaning.swift" }
            for file in readers {
                let code = CodeReader.bareCode(file), names = file.code.contains("StatusMeaning")
                let calls = code.contains("StatusMeaning.from(status:") || code.contains("StatusMeaning.isServerFailure(status:")
                if meaningCallers[file.name] != nil {
                    if !calls { found.append("\(file.name): named as a caller and asks no meaning") }
                } else if ownStatusReaders[file.name] != nil {
                    if statusSites(file) == 0 { found.append("\(file.name): named as a reader and reads no status") }
                    if names { found.append("\(file.name): keeps its own sentence and names the rule") }
                } else {
                    if statusSites(file) > 0 { found.append("\(file.name): reads a status beside the rule") }
                    if names { found.append("\(file.name): asks the rule and is not named") }
                }
            }
            let gone = Set(meaningCallers.keys).union(ownStatusReaders.keys).subtracting(readers.map(\.name))
            return found + gone.sorted().map { "\($0): named and gone" }
        }

        /// In the retry ladder 429 means wait, and the meaning is made behind
        /// it, so the ladder must never ask for one.
        @Test("whoever reads a status asks the one rule or is named with a reason, and the ladder never asks")
        func everyStatusReaderIsAccountedFor() throws {
            #expect(Set(Self.meaningCallers.keys).isDisjoint(with: Self.ownStatusReaders.keys))
            let sources = try Tree.shared.sources()
            let ladder = try #require(sources.first { $0.name == "Retry.swift" })
            let caller = try #require(sources.first { $0.name == "Artwork.swift" })
            try Fence.wholeSet(sources, offenders: [
                Self.planted("if http.statusCode == 401 {"), Self.planted("let m = StatusMeaning\n    .from(status:\n code)"),
                ladder.appending("\nlet m = StatusMeaning.from(status: 429)\n"), caller.replacing("StatusMeaning.from(", with: "Other.from("),
            ], rule: Self.statusFindings)
        }

        @Test("the reader of a status finds the question whatever the value is called, and no other number", arguments: [
            "return status == 401 || status >= 500", "if httpStatus == 404 { return .dead }",
            "case .http(let code, _) = api { return code == 404 }", "status.map { $0 == 429 || (500...599).contains($0) }",
            "guard (200...299).contains(status) else {", "    case 404: return nil",
        ])
        func theStatusReader(line: String) {
            #expect(Self.statusSites(Self.planted(line)) == 1)
            #expect(Self.statusSites(Self.planted("if frames % 300 == 0 {\nuseThumbnail: size <= 200\nif items.count > 256 {\ncase ..<120: return\n// statusCode")) == 0)
        }

        // MARK: Plain http

        /// The token travels inside the sealed session, so no text says it is
        /// open on the wire, and the two sentences that say what is hang on
        /// the catalog with their German.
        @Test("the sentences about plain http say what travels sealed")
        func theSentencesAreTheMeasuredOnes() throws {
            let old = ["the token in every request does not", "the token in the header of every request does not"]
            let new = ["This address is plain http. Your sign-in and everything the app exchanges with the service travel sealed inside the session. Only the first fetch of the service's key and the reachability check are open on the wire; from then on the app holds that key.",
                       "iOS does not allow plain http for this address, so the service was never asked."]
            let catalog = try Tree.shared.file("Sources/Localizable.xcstrings")
            try Fence.wholeSet(Tree.shared.files(in: ["Sources"], extensions: ["swift", "xcstrings"]),
                               offenders: old.map { Self.planted($0) } + new.map { catalog.replacing($0, with: "Other") }) { files in
                let german = Set(try StringCatalog.values(of: files.at(catalog.path)).filter { $0.language == "de" && !$0.text.isEmpty }.map(\.key))
                return files.flatMap { file in old.filter(file.text.contains).map { _ in "\(file.path): the old sentence" } }
                    + new.filter { !german.contains($0) }.map { "no German for: \($0.prefix(40))" }
            }
        }

        // MARK: The rows of the database

        /// The writes that may empty a row store. The compiler asks each
        /// write for the word; the reason stands here.
        static let emptyingStock: [String: (count: Int, reason: String)] = [
                "SyncQueue.swift": (1, "a sent entry leaves the queue; one that stayed would be sent again"),
                "DownloadManager.swift": (3, "the marks leave with the deleted downloads, the last one too; the mark of a download that ended after its last track goes again; the finished download of another music server gives way to the one the person taps"),
                "LocalLibrary.swift": (1, "the user deleted the item"),
                "MaerPlaylists.swift": (3, "the user deleted the list; the merge carries the account's removal marks; another account owns the device and the lists before rest on the shelf, read back"),
                "PodcastSubscriptions.swift": (6, "the person's own unsubscribe, the last one too, here or as a tombstone from another device, and its save held until the start has read the rows; a show handed over to Audiobookshelf leaves here, the only one too; another account owns the device and the shows before rest on the shelf, read back; the person hid a mirrored channel, the only one too"),
                "ShelfLogOwner.swift": (1, "the listen log and the listen history: another account owns the device and the entries before rest on the shelf, read back"),
                "ListenHistory.swift": (1, "another person signed in at Audiobookshelf, and the rows of the one before lie in `HeldHistory`, saved before they leave"),
                "PodcastListenLog.swift": (1, "another person signed in at Audiobookshelf, and the rows of the one before lie in `HeldHistory`, saved before they leave"),
                "CarrierRows.swift": (1, "a carrier's last entry of an owner went: the queue was sent, the other side holds nothing"),
                "HeldPlays.swift": (1, "the last play that waited was sent or given up, or its sign-in was deleted; one that stayed would count twice"),
                "EstimatedPlace.swift": (1, "the last place goes when its stand is written or a real stand went first; no place is the truth then"),
                "HeldUnfinished.swift": (2, "an answer that names nothing unfinished holds nothing to compare with; a set kept from before would take out a title put back on purpose at the next start; the server left the device, and its set is no baseline for the next account"),
                "ABSKnownEpisodes.swift": (1, "the server left the device, and the episodes it named are no baseline for the next account"),
        ]

        @Test("every write of rows that may empty its store is named with its reason")
        func onlyTheStockMayEmpty() throws {
            func writes(_ file: TreeFile) -> Int {
                file.text.contains("emptying:") ? CodeReader.count(#"emptying:\s*(?:RowEmptying)?\.allowed"#, in: file.code) : 0
            }
            try Fence.wholeSet(Tree.shared.sources(), offenders: [Self.planted("a.write(x, emptying: .allowed)"), Self.planted("b(emptying: RowEmptying.allowed)")]) {
                StockDrift.findings(counts: CodeReader.counts($0, writes), stock: Self.emptyingStock.mapValues(\.count))
            }
            #expect(writes(Self.planted("case allowed\nwrite(x, emptying: .refused)")) == 0)
        }

        /// The stores with a write chain of their own ask the rule of the
        /// keeper. A diff against nothing forgets what the start read.
        @Test("every write chain asks the one rule, and none compares against nothing by hand")
        func everyChainAsksTheRule() throws {
            let chains = ["ListeningStats.swift", "PodcastSubscriptions.swift", "RowKeeper.swift"]
            func byHand(_ file: TreeFile) -> Bool {
                guard file.text.contains("previous") else { return false }
                return CodeReader.count(#"apply\(previous:\s*\[:\]|knownValue\s*\?\?\s*(?:\[:?\]|ListeningStatsData\(\)|removable|\(?base\.removable)"#, in: file.code) > 0
            }
            let sources = try Tree.shared.sources()
            let keeper = try #require(sources.first { $0.name == "RowKeeper.swift" })
            try Fence.wholeSet(sources, offenders: [
                "_ = try await rows.apply(previous: [:], current: snapshot)", "rows.apply(previous: base.knownValue ?? [:], current: s)",
                "compute(previous: base.knownValue ?? [], current: snapshot)", "let previous = base.knownValue ?? removable.filter { _ in true }",
            ].map { Self.planted($0) } + [keeper.replacing(".refuses(", with: ".other(")]) { files in
                let asking = Set(files.filter { $0.code.contains(".previous(for:") && $0.code.contains(".refuses(") }.map(\.name))
                return files.filter(byHand).map { "\($0.name): compares against nothing" }
                    + chains.filter { !asking.contains($0) }.map { "\($0): does not ask the rule" }
            }
            #expect(!byHand(Self.planted("rows.apply(previous: base.previous(for: s), current: s)")))
        }

        /// The stores that open the database outside its folder, and the
        /// hooks of the app that ask it for its checkpoint.
        // STOCK WITHOUT SINGLE REASONS: the one reason stands above.
        static let connectionStock: [String: Int] = [
            "MaerApp.swift": 1,
            "MaerPlaylists.swift": 1, "PlayQueue.swift": 1, "PlaybackContext.swift": 1, "SyncQueue.swift": 1,
            "SyncHistoryStore.swift": 1, "LocalLibrary.swift": 1, "DownloadManager.swift": 1,
        ]

        static let importStock: [String: (count: Int, reason: String)] = [
            "PodcastImport.swift": (1, "foreign databases (Apple Podcasts, AntennaPod) opened immutable over a URI; the reader is for the app's own file"),
        ]

        static let keyedStock: [String: (count: Int, reason: String)] = [
            "ListeningStats.swift": (15, "the totals came before the keeper and read their two tables one by one, so one that cannot be read leaves the other standing"),
        ]

        /// Rows stand in `Sources/Storage`: the module of the database, its
        /// connection and a store read by hand are counted elsewhere, and a
        /// name for the store counts as the store. A whole replacement
        /// stands nowhere, every write is a diff against the rows there.
        @Test("rows have one home, and no store replaces its whole stock")
        func rowsHaveOneHome() throws {
            func sites(_ tokens: [String], _ file: TreeFile) -> Int {
                tokens.contains(where: file.text.contains) ? CodeReader.codeLines(file).count { line in tokens.contains(where: line.line.contains) } : 0
            }
            func keyed(_ file: TreeFile) -> Int {
                guard file.text.contains("KeyedRowStore<") else { return 0 }
                return sites(["KeyedRowStore<"] + CodeReader.groups(#"typealias\s+(\w+)\s*=\s*KeyedRowStore<"#, in: file.code).map { $0[1] }, file)
            }
            try Fence.wholeSet(Tree.shared.sources(), offenders: [
                Self.planted("import SQLite3"), Self.planted("let c = try MaerDatabase.shared.connection()"), Self.planted("let c = SQLiteConnection(url)"),
                Self.planted("let n = try await rows.replaceAll(stock)"), Self.planted("let b = KeyedRowStore<Int>.self"),
                Self.planted("    func replaceAll(_ rows: [Row]) {", in: "Sources/Storage"),
            ]) { files in
                let outside = files.filter { !$0.path.hasPrefix("Sources/Storage/") }
                func drift(_ stock: [String: Int], _ count: (TreeFile) -> Int) -> [String] {
                    StockDrift.findings(counts: CodeReader.counts(outside, count), stock: stock)
                }
                return allOf(
                    (files.count > outside.count ? [] : ["no file in the home of the rows was read"]),
                    drift(Self.importStock.mapValues(\.count)) { sites(["import SQLite3"], $0) }.map { "the module: \($0)" },
                    drift(Self.connectionStock) { sites(["SQLiteConnection(", "MaerDatabase.shared"], $0) }.map { "the connection: \($0)" },
                    drift(Self.keyedStock.mapValues(\.count), keyed).map { "a store read by hand: \($0)" },
                    drift([:]) { sites(["replaceAll("], $0) }.map { "a whole replacement: \($0)" },
                    files.filter { sites(["func replaceAll("], $0) > 0 }.map { "\($0.name): a store that replaces its whole stock" })
            }
            #expect(keyed(Self.planted("typealias T = KeyedRowStore<Int>\nlet a: T.Load\nlet b = KeyedRowStore<Int>.self")) == 3)
        }

        // MARK: Singletons

        /// The lines that reach a singleton. The session of the sign-in
        /// window is a policy (`.shared` with Safari) and reaches none.
        static func sharedLines(_ file: TreeFile) -> Int {
            guard file.text.contains(".shared") else { return 0 }
            return CodeReader.codeLines(file).count { _, line in
                line.contains(".shared")
                    && CodeReader.count(#"\.shared\b"#, in: line.replacingOccurrences(of: "preferredBrowserSession: .shared", with: "")) > 0
            }
        }

        /// A line that moves behind a door leaves the views and stands in the
        /// file of the door: when the first number fell and the second did
        /// not, it was a move and nothing was decoupled. Both are written
        /// back as counted.
        static let sharedInViews = 381
        static let sharedInSources = 842

        @Test("the lines that reach a singleton stand at their stock, in the views and in all sources")
        func singletonsStandAtTheirStock() throws {
            try Fence.wholeSet(Tree.shared.sources(), offenders: [
                Self.planted("let vm = PlayQueue.shared", in: "Sources/Views"), Self.planted("let vm = PlayQueue.shared", in: "Sources/Models"),
            ]) { files in
                let views = files.filter { $0.path.hasPrefix("Sources/Views/") }.reduce(0) { $0 + Self.sharedLines($1) }
                let all = files.reduce(0) { $0 + Self.sharedLines($1) }
                return [StockDrift.total(views, stock: Self.sharedInViews).map { "views: \($0)" },
                        StockDrift.total(all, stock: Self.sharedInSources).map { "sources: \($0)" }].compactMap { $0 }
            }
            #expect(Self.sharedLines(Self.planted("let vm = PlayQueue.shared\n// PlayQueue.shared in a comment\nlet x = sharedCount")) == 1)
            #expect(Self.sharedLines(Self.planted("try await s.authenticate(using: u, preferredBrowserSession: .shared)")) == 0)
            #expect(Self.sharedLines(Self.planted("try await s.authenticate(using: u, preferredBrowserSession: .shared, x: Store.shared)")) == 1)
        }
    }
}
