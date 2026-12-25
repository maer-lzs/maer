// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// What every page with a sign-in of a source holds, read over all the
    /// views, so a page that comes later is held to it as well.
    @Suite struct AccountFormFenceTests {
        private static let forms = ["Subsonic": "Sources/Views/SubsonicSourceView.swift",
                                    "Jellyfin": "Sources/Views/JellyfinSourceView.swift",
                                    "gpodder": "Sources/Views/GPodderSettingsView.swift"]

        private static func views() throws -> [TreeFile] { try Tree.shared.files(in: ["Sources/Views"]) }

        // MARK: Leaving a page

        static let leaving = OneDecision("SourcePageWrite.savesOnLeaving(", in: "Sources/Models/ViewWriteRules.swift", askedIn: [
            "Sources/Views/GPodderSettingsView.swift": ["SourcePageWrite.savesOnLeaving(addressField: serverURL, userField: username, passwordField: password.text, storedAddress: AppStorageKeys.gpodderServerURLValue, storedUser: AppStorageKeys.gpodderUsernameValue, storedPassword: Self.secret.field)"],
            "Sources/Views/JellyfinSourceView.swift": ["SourcePageWrite.savesOnLeaving(addressField: serverURL, userField: username, passwordField: password.text, storedAddress: AppStorageKeys.jellyfinServerURLValue, storedUser: AppStorageKeys.jellyfinUsernameValue, storedPassword: Self.secret.field)"],
            "Sources/Views/SubsonicSourceView.swift": ["SourcePageWrite.savesOnLeaving(addressField: serverURL, userField: username, passwordField: password.text, keyField: apiKey.text, storedAddress: AppStorageKeys.subsonicServerURLValue, storedUser: AppStorageKeys.subsonicUsernameValue, storedPassword: Self.secret.field, storedKey: apiKeyAtOpen)"],
        ])

        @Test("whether leaving a page stores its fields is decided in one function")
        func leavingIsDecidedOnce() throws { try Fence.decision(Self.leaving, in: try Tree.shared.sources()) }

        @Test("a page that asks whether leaving stores keeps the draft and says that it is one")
        func aDraftIsKeptAndSaid() throws {
            let form = try Tree.shared.file("Sources/Views/JellyfinSourceView.swift")
            Fence.eachFile(try Self.views(), offenders: [
                form.replacing("SourceDraft.save(", with: "print("),
                form.replacing("-draft-note\"", with: "-note\""),
            ]) { file in
                guard file.code.contains("SourcePageWrite.savesOnLeaving(") else { return [] }
                return ["SourceDraft.save(", "-draft-note\""].filter { !file.code.contains($0) }.map { "without \($0)" }
            }
        }

        // MARK: A sign-in the keychain did not take

        /// The setters of `AppStorageKeys` that write the keychain, each with
        /// the line that declares it.
        static func keychainSetters(in keys: TreeFile) -> [(name: String, line: String)] {
            var setters: [(name: String, line: String)] = []
            var rest = keys.code[...]
            while let found = rest.range(of: "static func set") {
                let line = String(rest[found.lowerBound...].prefix { $0 != "\n" })
                let end = rest[found.upperBound...].range(of: "\n    }\n")?.lowerBound ?? rest.endIndex
                if rest[found.lowerBound..<end].contains("KeychainStore.save(") {
                    setters.append((String(line.dropFirst("static func ".count).prefix { $0 != "(" }), line))
                }
                rest = rest[found.upperBound...]
            }
            return setters
        }

        /// The calls that store a sign-in and answer whether it was kept.
        private static func saves(_ setters: [String]) -> [String] {
            setters.map { "AppStorageKeys.\($0)(" }
                + ["PinchflatClient.setServer(", "PinchflatClient.signIn(", "MaerSyncSignIn.store("]
        }

        /// Whether a text stores a sign-in; one with an empty value deletes it.
        private static func savesASignIn(_ call: String, setters: [String]) -> Bool {
            guard let save = saves(setters).first(where: { call.contains($0) }) else { return false }
            return !call.contains(save + "\"\")")
        }

        /// What may stand before a call whose answer is dropped.
        private static let beforeADrop = Pattern(#"^\s*(?:_ = )?(?:try[?!]? )?(?:await )?"#)

        @Test("no save of a sign-in drops the keychain's answer, but the ones that delete")
        func noSaveDropsItsAnswer() throws {
            let home = "Sources/Models/AppStorageKeys.swift"
            let keys = try Tree.shared.file(home)
            let password = "static func setJellyfinPassword(_ value: String) -> Bool {"
            try Fence.wholeSet(try Tree.shared.sources(), offenders: [
                TreeFile(path: "Sources/Views/Planted.swift", text: "    AppStorageKeys.setJellyfinPassword(password)\n"),
                TreeFile(path: "Sources/Views/Planted.swift", text: "    MaerSyncSignIn.store(access, owner: account)\n"),
                TreeFile(path: "Sources/Views/Planted.swift", text: "    try await PinchflatClient.signIn(url: url)\n"),
                TreeFile(path: "Sources/Views/Planted.swift", text: "    _ = PinchflatClient.setServer(url: url)\n"),
                keys.replacing(password, with: "static func setJellyfinPassword(_ value: String) {"),
                keys.appending("    KeychainStore.save(value, forKey: key)\n"),
            ]) { files in
                let keys = try files.at(home)
                let setters = Self.keychainSetters(in: keys)
                var found = setters.filter { !$0.line.contains("-> Bool {") }.map { "\($0.name) does not say whether it was kept" }
                if setters.count < 6 { found.append("the setters were not read: \(setters.map(\.name))") }
                func dropped(_ line: String, _ calls: [String]) -> Bool {
                    guard calls.contains(where: { line.contains($0) }) else { return false }
                    let line = Self.beforeADrop.replacing(in: line, with: "")
                    return calls.contains { line.hasPrefix($0) }
                }
                found += keys.lines.filter { dropped($0, ["KeychainStore.save("]) }.map { "\(home): \($0)" }
                let calls = Self.saves(setters.map(\.name))
                for file in files where calls.contains(where: { file.text.contains($0) }) {
                    found += file.lines.filter { dropped($0, calls) && Self.savesASignIn($0, setters: setters.map(\.name)) }
                        .map { "\(file.path): \($0.trimmingCharacters(in: .whitespaces))" }
                }
                return found
            }
        }

        @Test("a page that stores a sign-in says the sentence of one the keychain did not take")
        func everyFormSaysTheSentence() throws {
            let setters = Self.keychainSetters(in: try Tree.shared.file("Sources/Models/AppStorageKeys.swift")).map(\.name)
            let page = try Tree.shared.file("Sources/Views/MaerSyncSettingsView.swift")
            Fence.eachFile(try Self.views(), offenders: [
                page.replacing("notStoredSentence", with: "errorSentence"),
                TreeFile(path: "Sources/Views/Planted.swift", text: "if !AppStorageKeys.setSubsonicPassword(password) { return }"),
            ]) { file in
                guard Self.savesASignIn(file.code, setters: setters), !file.code.contains("notStoredSentence") else { return [] }
                return ["stores a sign-in and never says that it was not kept"]
            }
        }

        /// The sentences the page of the podcasts owes beside those of its
        /// feeds: the secret of PodcastIndex, and Pinchflat when the page
        /// opens and after a sign-in.
        static let podcastPage = [
            (sentence: "KeychainStore.notStoredSentence(forKeys: [KeychainKey.podcastIndexSecret])", count: 1),
            (sentence: "KeychainStore.notStoredSentence(forKeys: PinchflatClient.signInKeys(for: url))", count: 2),
        ]

        @Test("the page of the podcasts says the sentence for each sign-in it stores, not for one of them")
        func everyFieldOfThePodcastPageSaysTheSentence() throws {
            let page = try Tree.shared.file("Sources/Views/PodcastSourceView.swift")
            Fence.eachFile([page], offenders: Self.podcastPage.map { page.replacing($0.sentence, with: "nil") }) { file in
                Self.podcastPage.filter { file.count(of: $0.sentence) != $0.count }
                    .map { "\($0.sentence) \(file.count(of: $0.sentence)) times" }
            }
        }

        /// What follows a sign-in to Mär Sync and reads or hands on the new
        /// access. Before the bare token is kept, the sign-in may still be
        /// taken back.
        static let afterTheToken = ["MaerSyncCarriers.session.reloadAccess()", "PodcastFeedAuth.rewriteAll(", "AccessFollowers.followAll("]

        @Test("a sign-in to Mär Sync lets the session, the feeds and the followers go on only behind the kept token")
        func nothingFollowsBeforeTheToken() throws {
            let signIn = try Tree.shared.file("Sources/Networking/MaerSyncSignIn.swift")
            let keep = "        let kept = keepToken("
            Fence.eachFile([signIn], offenders: Self.afterTheToken.flatMap { step in
                [signIn.replacing(keep, with: "        \(step)\n" + keep), signIn.replacing(step, with: "gone(")]
            }) { file in
                guard let start = file.code.range(of: "static func store(") else { return ["store is gone"] }
                let rest = file.code[start.upperBound...]
                let body = rest[..<(rest.range(of: "\n    }\n")?.lowerBound ?? rest.endIndex)]
                guard let refused = body.range(of: "guard kept else {"),
                      let end = body[refused.upperBound...].range(of: "\n        }\n") else { return ["store goes on without the token"] }
                return Self.afterTheToken.compactMap { step in
                    guard let at = body.range(of: step) else { return "store lost \(step)" }
                    return at.lowerBound < end.upperBound ? "\(step) runs before the token is kept" : nil
                }
            }
        }

        @Test("a button of a form asks no server while the keychain did not take the sign-in")
        func noButtonAsksWithASignInNotKept() throws {
            let stop = "if sayNotStored() { return }"
            let asks = ["SourceConnectionTest.run(", ".syncLibraryNow()", "isSyncing = true"]
            let files = try Tree.shared.files(Self.forms.values.sorted())
            Fence.eachFile(files, offenders: files.map { $0.replacing(stop, with: "sayNotStored()") }) { file in
                // The two buttons, each up to the end of its function.
                ["private func testConnection() {", "private func syncNow() {"].flatMap { head -> [String] in
                    guard let start = file.code.range(of: head) else { return ["\(head) is gone"] }
                    let rest = file.code[start.upperBound...]
                    let body = rest[..<(rest.range(of: "\n    }\n")?.lowerBound ?? rest.endIndex)]
                    guard let ask = asks.compactMap({ body.range(of: $0)?.lowerBound }).min() else { return ["\(head) asks nothing"] }
                    let stands = body.range(of: stop).map { $0.lowerBound < ask } ?? false
                    return stands ? [] : ["\(head) goes to the server with a sign-in not kept"]
                }
            }
        }

        // MARK: Storing an address

        /// The pages that write a server's address into the settings, each
        /// at one place, its one way to store an account. The seeded test
        /// data write theirs on a fresh device, and the start of gpodder's
        /// round writes the same address back without the login in it.
        /// STOCK WITHOUT SINGLE REASONS: one line writes the address in each
        /// file, inside its one way to store an account.
        static let writers: [String: Int] = ["Sources/Views/SubsonicSourceView.swift": 1, "Sources/Views/JellyfinSourceView.swift": 1,
                                             "Sources/Views/GPodderSettingsView.swift": 1, "Sources/UITestSeed.swift": 1,
                                             "Sources/Networking/GPodderSync.swift": 1]
        /// What a page that writes an address must ask and say.
        static let beforeAnAddress = ["ServerAddressSwitch.dropsEncryption(", "setStatus(ErrorSentence.encryptionDropped, isError: true)"]

        @Test("an address is stored in one place per page, and the page asks whether it drops the encryption and says so")
        func anAddressIsStoredInOnePlacePerPage() throws {
            func writes(in file: TreeFile) -> Int {
                file.code.matches(of: #/AppStorageKeys\.(?:jellyfin|subsonic|gpodder)ServerURLValue = /#).count
            }
            let page = try Tree.shared.file("Sources/Views/JellyfinSourceView.swift")
            let second = TreeFile(path: "Sources/Providers/Planted.swift", text: "AppStorageKeys.jellyfinServerURLValue = address")
            try Fence.wholeSet(try Tree.shared.sources(), offenders: [second, page.appending(second.text)]
                               + Self.beforeAnAddress.map { page.replacing($0, with: "_ = (") }) { files in
                var counts: [String: Int] = [:]
                for file in files where writes(in: file) > 0 { counts[file.path] = writes(in: file) }
                let silent = files.filter { file in
                    file.path.hasPrefix("Sources/Views/") && writes(in: file) > 0
                        && !Self.beforeAnAddress.allSatisfy { file.code.contains($0) }
                }.map { "\($0.path) stores an address and does not say that it drops the encryption" }
                return StockDrift.findings(counts: counts, stock: Self.writers) + silent
            }
        }

        /// How each page asks whether an address drops the encryption, and
        /// how its answer reaches the sentence, each once with every run of
        /// whitespace as one space.
        static let dropped = [
            "Sources/Views/SubsonicSourceView.swift": [question("subsonic"), "dropped = stored.dropped", sentence("dropped")],
            "Sources/Views/JellyfinSourceView.swift": [question("jellyfin"), sentence("dropped")],
            "Sources/Views/GPodderSettingsView.swift": [question("gpodder"), sentence("kept.dropped")],
        ]
        private static func question(_ source: String) -> String {
            "let dropped = ServerAddressSwitch.dropsEncryption(from: AppStorageKeys.\(source)ServerURLValue, to: SourcePageWrite.typed(serverURL))"
        }
        private static func sentence(_ answer: String) -> String {
            "if \(answer) { setStatus(ErrorSentence.encryptionDropped, isError: true) }"
        }

        @Test("each page asks from the stored address to the typed one, before it stores, and says the sentence for a yes")
        func eachPageSaysTheDroppedEncryption() throws {
            let store = "let kept = Self.keep("
            for (path, passages) in Self.dropped.sorted(by: { $0.key < $1.key }) {
                let page = try Tree.shared.file(path)
                var offenders = passages.map { page.replacing($0, with: "_ = false") }
                offenders.append(page.replacing(".dropsEncryption(from: ", with: ".dropsEncryption(to: "))
                offenders += ["if dropped {", "if kept.dropped {"].filter { page.code.contains($0) }
                    .map { page.replacing($0, with: $0.replacingOccurrences(of: "if ", with: "if !")) }
                // The one page whose view asks itself: stored first, the
                // answer would always be no.
                if page.name == "JellyfinSourceView.swift", page.code.contains(store) {
                    let head = "private func save(committed: Bool) {"
                    offenders.append(page.replacing(head, with: head + "\n        \(store)fields)"))
                }
                Fence.eachFile([page], offenders: offenders) { file in
                    let code = file.squeezed
                    var found = passages.filter { code.components(separatedBy: $0).count != 2 }
                    if let stored = code.range(of: store), let asked = code.range(of: "let dropped = "), stored.lowerBound < asked.lowerBound {
                        found.append("stores before it asks")
                    }
                    return found
                }
            }
        }

        /// Where a page hands its fields to its one way of storing them.
        static let hands: [(page: String, call: String, count: Int)] = [
            ("Sources/Views/SubsonicSourceView.swift", "Self.storeAddress(serverURL: ", 1),
            // The fields, and the account a Quick Connect sign-in brings.
            ("Sources/Views/JellyfinSourceView.swift", "Self.keep(serverURL: ", 2),
            ("Sources/Views/GPodderSettingsView.swift", "Self.keep(serverURL: ", 1),
        ]

        /// What a page does with the answer: the field takes the password
        /// that stays, so the one of another server is not stored again, and
        /// a password not kept is said.
        static let answers: [(page: String, line: String)] = [
            ("Sources/Views/SubsonicSourceView.swift", "password.settle(stored.password, stored: Self.secret.field, saysWhy: !dropped)"),
            ("Sources/Views/JellyfinSourceView.swift", "password.settle(kept, stored: Self.secret.field, saysWhy: !dropped)"),
            ("Sources/Views/GPodderSettingsView.swift", "password.settle(kept.password, stored: Self.secret.field, saysWhy: !kept.dropped)"),
            ("Sources/Views/GPodderSettingsView.swift", "if kept.refused { sayNotStored() }"),
        ]

        @Test("each page hands its fields to the one way it stores them and takes its answer")
        func theFieldsGoTheOneWay() throws {
            for (path, passage, wanted) in Self.hands.map({ ($0.page, $0.call, $0.count) }) + Self.answers.map({ ($0.page, $0.line, 1) }) {
                let page = try Tree.shared.file(path)
                Fence.eachFile([page], offenders: [page.replacing(passage, with: "fixed(")]) { file in
                    let count = file.squeezed.components(separatedBy: passage).count - 1
                    return count == wanted ? [] : ["\(passage) \(count) times"]
                }
            }
        }

        @Test("the log lines of a forgotten sign-in carry no address and no access")
        func theForgetLogsNoValue() throws {
            let words = ["address switch: the ", "address drops encryption: the ", "account switch: the "]
            let planted = "Logger.music.notice(\"JELLYFIN address switch: the password of \\(url, privacy: .public) is forgotten\")"
            let sources = try Tree.shared.sources().filter { !$0.path.hasSuffix("/SyncQueue.swift") }
            let lines = sources.flatMap(\.lines).filter { line in line.contains("Logger.") && words.contains { line.contains($0) } }
            #expect(lines.count >= 8, "the fence sees too few lines: \(lines.count)")
            Fence.eachFile(sources, offenders: [TreeFile(path: "Sources/Providers/Planted.swift", text: planted)]) { file in
                file.lines.filter { line in
                    line.contains("Logger.") && line.contains("\\(") && words.contains { line.contains($0) }
                }
            }
        }

        // MARK: The refused local network

        static let localNetwork = OneDecision("LocalNetworkAccess.isDenied(", in: "Sources/Models/LocalNetworkAccess.swift",
                                              askedIn: ["Sources/Networking/AccessGuard.swift": [
                                                  "LocalNetworkAccess.isDenied(host: base.host, code: code, deviceOnline: online)",
                                              ]])

        @Test("whether iOS refused the local network is decided in one function, asked by the sentence of the forms")
        func theLocalNetworkIsDecidedOnce() throws {
            try Fence.decision(Self.localNetwork, in: try Tree.shared.sources())
        }

        /// The pages that ask the shared sentence and offer no way to the
        /// settings. Each is a gap of the app; an entry goes with its repair.
        static let withoutAWay: Set = ["Sources/Views/MaerSyncSettingsView.swift", "Sources/Views/PodcastSourceView.swift"]

        @Test("a page that may say the refused local network offers the way to the settings")
        func thePagesOfferTheWay() throws {
            let asks = ["AccessGuard.sentence(", "SourceConnectionTest.run(", "viewModel.connect()"]
            let way = "LocalNetworkSettingsButton("
            let setup = try Tree.shared.file("Sources/Views/SetupView.swift")
            let footer = try Tree.shared.file("Sources/Views/SourceStatusFooter.swift")
            let form = try Tree.shared.file("Sources/Views/SubsonicSourceView.swift")
            try Fence.wholeSet(try Self.views(), offenders: [
                setup.replacing(way, with: "Text("), footer.replacing(way, with: "Text("),
                form.replacing("SourceStatusFooter(", with: "Text("),
            ]) { files in
                let footerOffers = try files.at(footer.path).code.contains(way)
                let without = Set(files.filter { file in
                    asks.contains { file.code.contains($0) } && !file.code.contains(way)
                        && !(footerOffers && file.code.contains("SourceStatusFooter("))
                }.map(\.path))
                return without.symmetricDifference(Self.withoutAWay).sorted()
            }
        }

        // MARK: What a source still needs

        @Test("no source words by itself what it still needs")
        func noSourceWordsItsReadiness() throws {
            let sentences = ["Enter server, username and password", "\"Enter the server address.\"", "\"Enter your username and password.\"",
                             "\"Turn this source on first: the switch above is off.\""]
            let home = "Sources/Models/SourceReadiness.swift"
            Fence.eachFile(try Tree.shared.sources().filter { $0.path != home }, offenders: sentences.map {
                TreeFile(path: "Sources/Providers/Planted.swift", text: "return String(localized: \($0))")
            }) { file in sentences.filter { file.code.contains($0) } }
        }

        @Test("a page that reads a typed address itself names one that does not read with the one sentence")
        func anAddressThatDoesNotReadIsNamed() throws {
            let sentence = "SourceReadiness.unreadableAddress.sentence"
            let page = try Tree.shared.file("Sources/Views/PodcastSourceView.swift")
            Fence.eachFile(try Self.views(), offenders: [page.replacing(sentence, with: "\"\"")]) { file in
                file.code.contains(".normalizedServerURL(from:") && !file.code.contains(sentence) ? ["names no unreadable address"] : []
            }
        }

        @Test("a subscription goes to the server unless the person said no: every page that shows the switch starts from on")
        func theServerSwitchStartsFromOn() throws {
            let key = "AppStorageKeys.podcastSubscribeToServer"
            Fence.eachFile(try Self.views(), offenders: [
                TreeFile(path: "Sources/Views/Planted.swift", text: "@AppStorage(\(key)) private var subscribeToServer = false"),
                TreeFile(path: "Sources/Views/Planted.swift", text: "@State private var subscribeToServer = true"),
            ]) { file in
                file.lines.filter { $0.contains("var subscribeToServer") && !$0.contains("@AppStorage(\(key)) private var subscribeToServer = true") }
            }
        }

        @Test("a rule that names the switch of a page gets that switch, not a value composed with the areas")
        func noComposedValueStandsForTheSwitch() throws {
            Fence.eachFile(try Tree.shared.sources(), offenders: ["sourceEnabled:", "sourceOn:"].map {
                TreeFile(path: "Sources/Providers/Planted.swift", text: "SourceReadiness.missing(active: on,\n    \($0)\n        AppStorageKeys.jellyfinActive, address: a)")
            }) { file in
                file.squeezed.matches(of: #/source(?:Enabled|On): ?([^,)]*)/#).map { String($0.output.0) }.filter { $0.contains("Active") }
            }
        }
    }

    /// A source that did not answer: one sentence, and the code of the
    /// fetch behind it on every way to a page.
    @Suite struct NoAnswerFenceTests {
        static let sentence = OneDecision("ErrorSentence.noAnswer(", in: "Sources/Models/ErrorSentence.swift", askedIn: [
            "Sources/CarPlay/CarPlaySceneDelegate.swift": ["ErrorSentence.noAnswer(code: code)"],
            "Sources/Models/RadioModels.swift": ["ErrorSentence.noAnswer(code: code)"],
            "Sources/Models/ActionRefusal.swift": ["ErrorSentence.noAnswer(code: code)"],
        ], beside: [(#"ErrorSentence\.with\(String\(localized: "The source did not answer\."\)"#,
                     #"ErrorSentence.with(String(localized: "The source did not answer."), code: code)"#)])

        @Test("the sentence of a source that did not answer is put together in one function")
        func theSentenceIsMadeOnce() throws { try Fence.decision(Self.sentence, in: try Tree.shared.sources()) }

        @Test("a page of the car that says a fetch failed hands its code on")
        func theCarHandsTheCodeOn() throws {
            let car = try Tree.shared.file("Sources/CarPlay/CarPlaySceneDelegate.swift")
            Fence.eachFile([car], offenders: [car.replacing("code: answer.code, ", with: ""),
                                              car.replacing("code: albums.code", with: "code: nil")]) { file in
                // A failure read from an answer, with the argument behind it.
                let calls = file.squeezed.matches(of: #/failed: (\w+)\.failed[^,)]*[,)] ?([^,)]*)/#)
                return calls.isEmpty ? ["no failed fetch was read"]
                    : calls.filter { $0.output.2 != "code: \($0.output.1).code" }.map { String($0.output.0) }
            }
        }

        @Test("the radio tab hands the code of its failed run to the page and to the line above standing rows")
        func theRadioTabHandsTheCodeOn() throws {
            let tab = try Tree.shared.file("Sources/Views/Radio/RadioView.swift")
            let sentence = "RadioFailureLine.sentence(online: isOnline, code: code)"
            // The region asks several lists and has no single code.
            let twice = ["code: discoveryFailureCode", "discoveryFailureCode = topCode"]
            Fence.eachFile([tab], offenders: [
                tab.replacing(".line, code: discoveryFailureCode", with: ".line, code: nil"),
                tab.replacing(sentence, with: "RadioFailureLine.sentence(online: isOnline, code: nil)"),
                tab.replacing("discoveryFailureCode = topCode", with: "discoveryFailureCode = nil"),
            ]) { file in
                twice.filter { file.code.components(separatedBy: $0).count - 1 != 2 } + (file.code.contains(sentence) ? [] : [sentence])
            }
        }
    }

    /// The rows of Continue rank a title by the moment its card names.
    @Suite struct LastPlayedFenceTests {
        static let words = [
            OneDecision("CardStatusLine.bookText(", in: "Sources/Views/CardStatusLine.swift",
                        askedIn: ["Sources/Views/BookFeaturedCard.swift": ["CardStatusLine.bookText(entry)"],
                                  "Sources/Views/MixedMediaPage.swift": ["CardStatusLine.bookText(entry)"]]),
            OneDecision("CardStatusLine.episodeText(", in: "Sources/Views/CardStatusLine.swift",
                        askedIn: ["Sources/Views/PodcastsView.swift": ["CardStatusLine.episodeText(item)"],
                                  "Sources/Views/MixedMediaPage.swift": ["CardStatusLine.episodeText(item)"],
                                  "Sources/Views/Podcasts/PodcastComponents.swift": ["CardStatusLine.episodeText(item)"]]),
        ]

        @Test("the cards and the pages take the words of a title from the one place")
        func theCardsTakeTheirWordsFromOnePlace() throws {
            for word in Self.words { try Fence.decision(word, in: try Tree.shared.sources()) }
        }

        @Test("whoever ranks by the moment a title was last heard hands in what plays right now")
        func everyRankKnowsWhatPlays() throws {
            let ranks = "HomeSections.lastPlayedMs("
            let rows = try Tree.shared.file("Sources/ViewModels/SharedRows.swift")
            let playing = "playingNowMs: PlayingNow.momentMs("
            Fence.eachFile(try Tree.shared.sources(), offenders: [
                rows.replacing(playing, with: "playingNowMs: moment("),
                TreeFile(path: "Sources/Views/Planted.swift", text: "let ts = \(ranks)local: 0, server: stand)\nlet x = \(playing)forId: id)"),
            ]) { file in
                var found: [String] = []
                var rest = file.code[...]
                while let start = rest.range(of: ranks) {
                    var depth = 1
                    var index = start.upperBound
                    while index < rest.endIndex, depth > 0 {
                        if rest[index] == "(" { depth += 1 } else if rest[index] == ")" { depth -= 1 }
                        index = rest.index(after: index)
                    }
                    let call = rest[start.lowerBound..<index]
                    if !call.contains(playing) { found.append(String(call)) }
                    rest = rest[index...]
                }
                return found
            }
        }
    }

    /// The tabs take their settings as one value from a thin shell: a tab
    /// that watches a setting itself is drawn again at every switch of tab.
    @Suite struct TabStorageFenceTests {
        /// A view from its declaration to the closing brace at the start of
        /// a line, comments left out.
        static func view(_ name: String, in file: TreeFile) -> String {
            guard let begin = file.code.range(of: "struct \(name): View {") else { return "" }
            let rest = file.code[begin.lowerBound...]
            return String(rest[..<(rest.range(of: "\n}\n")?.upperBound ?? rest.endIndex)])
        }

        @Test("no tab holds a setting itself")
        func noTabHoldsASetting() throws {
            let tabs = ["HomeView": "Sources/Views/HomeView.swift", "PodcastsView": "Sources/Views/PodcastsView.swift",
                        "MusicView": "Sources/Views/Music/MusicView.swift", "RadioView": "Sources/Views/Radio/RadioView.swift"]
            for (name, path) in tabs {
                let tab = try Tree.shared.file(path)
                let head = "struct \(name): View {"
                Fence.eachFile([tab], offenders: [tab.replacing(head, with: head + "\n    @AppStorage(\"k\") private var x = true"),
                                                  tab.replacing(head, with: "struct Other: View {")]) { file in
                    let view = Self.view(name, in: file)
                    if view.isEmpty { return ["\(name) not found"] }
                    return view.contains("@AppStorage(") ? ["\(name) holds a setting"] : []
                }
            }
        }

        @Test("the reader of a view ends at the view and passes a comment that names the wrapper")
        func theReaderEndsAtTheView() {
            let other = "struct HomeView: View {\n    let settings: HomeTabSettings\n}\nstruct Other: View {\n    @AppStorage(\"k\") private var x = true\n}\n"
            let comment = "struct HomeView: View {\n    // @AppStorage(\"k\") stands in the shell\n    let settings: HomeTabSettings\n}\n"
            for text in [other, comment] {
                let view = Self.view("HomeView", in: TreeFile(path: "Sources/Views/HomeView.swift", text: text))
                #expect(view.contains("let settings") && !view.contains("@AppStorage("), "\(view)")
            }
        }

        /// The settings the shells watch: each one of a tab's value, and the
        /// notice of the folders, which is written where it is watched.
        static let watched = ["ColourPreview.colourfulStartKey"] + [
            "homeRecommendations", "rowHomeDiscoverMusicVisible", "rowHomeDiscoverBooksVisible", "rowHomeRediscoverVisible",
            "rowHomeRecentlyAddedVisible", "rowPodcastsRadioPlaysVisible", "rowPodcastsRecommendedVisible",
            "podcastsPinchflatInSubscriptions", "podcastsPremiumInSubscriptions", "podcastSortOption", "podcastFoldersNoticePending",
            "musicSortOption", "jamendoRowVisible", "rowRadioCatalogVisible",
        ].map { "AppStorageKeys.\($0)" }

        /// The notice of the folders, which opens by the setting watched.
        static let notice = "isPresented: $foldersNoticePending"

        @Test("the shells watch every setting of the tabs and open the notice by it, and the library shows the shells")
        func theShellsWatchEverySetting() throws {
            let shells = try Tree.shared.file("Sources/Views/TabShells.swift")
            let library = try Tree.shared.file("Sources/Views/LibraryView.swift")
            let shown = ["HomeTab(", "PodcastsTab(", "MusicTab(", "RadioTab("]
            var offenders = [shells.appending("    @AppStorage(AppStorageKeys.unknown) private var x = true\n")]
            offenders += Self.watched.map { shells.replacing("@AppStorage(\($0))", with: "@State") }
            offenders.append(shells.replacing(Self.notice, with: "isPresented: .constant(false)"))
            offenders += shown.map { library.replacing($0, with: "Text(") }
            try Fence.wholeSet([shells, library], offenders: offenders) { files in
                let code = try files.at(shells.path).code
                let held = code.matches(of: #/@AppStorage\(([A-Za-z.]+)\)/#).map { String($0.output.1) }
                let library = try files.at(library.path).code
                return Set(held).symmetricDifference(Self.watched).sorted() + shown.filter { !library.contains($0) }
                    + (code.contains(Self.notice) ? [] : ["the notice of the folders never opens"])
            }
        }
    }
}
