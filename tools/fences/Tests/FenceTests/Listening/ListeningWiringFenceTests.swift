// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

/// How often a form stands in a text.
private func count(_ form: String, in text: String) -> Int { text.components(separatedBy: form).count - 1 }

/// The body of every function of a file by its name, comment lines gone. A
/// function ends at the brace that stands at its own indentation.
private func functions(of file: TreeFile) -> [(name: String, body: String)] {
    let lines = file.code.components(separatedBy: "\n")
    var out: [(name: String, body: String)] = []
    for (index, line) in lines.enumerated() {
        guard let head = line.range(of: "func ") else { continue }
        let name = String(line[head.upperBound...].prefix { $0.isLetter || $0.isNumber || $0 == "_" })
        guard !(line.contains("{") && line.hasSuffix("}")) else { out.append((name, line)); continue }
        let end = String(line.prefix { $0 == " " }) + "}"
        guard !name.isEmpty, let close = lines[(index + 1)...].firstIndex(where: { $0 == end }) else { continue }
        out.append((name, lines[index...close].joined(separator: "\n")))
    }
    return out
}

extension SourceFences {
    /// Wires that no case of the app's tests can pull: the code runs only
    /// inside a view, a widget, the shared session or a callback of the
    /// system. What the called rule answers has its own cases.
    @Suite struct ListeningWireFenceTests {
        struct Wire: Sendable, CustomTestStringConvertible {
            let path: String
            /// The call, its white space as one space.
            let form: String
            /// How often it stands: a further place is a finding too.
            var times = 1
            let promise: String

            var testDescription: String { "\(path): \(form)" }
        }

        static let wires: [Wire] = [
            Wire(path: "Sources/Views/ResumeMessageBanner.swift", form: ".accessibilityHint(Text(LocalizedStringKey(Self.tapHint(leadsToDecision: hint.leadsToDecision, leadsToSources: hint.leadsToSources, canDecide: onDecision != nil))))",
                 promise: "the pill reads out what its tap does"),
            Wire(path: "Sources/ViewModels/PlayerCoordinator.swift", form: "self.notices = Self.appNotices() } followNetwork()",
                 promise: "the app's coordinator builds its channel and hears the network"),
            Wire(path: "Sources/ViewModels/PlayerViewModel.swift", form: "systemNotices: NotificationCenter = .default",
                 promise: "the app's player hears the system through the system's own centre"),
            Wire(path: "Sources/Networking/PlaybackClaimSync.swift", form: #"var saysHeld: (Bool) -> Void = { held in if held { Logger.player.notice("CLAIM verdict held: no lasting device id") } else { Logger.player.notice("CLAIM verdict under the lasting id") } }"#,
                 promise: "the log says that the verdict on a claim waits for the device id, and that it no longer does"),
            Wire(path: "Sources/ViewModels/PlayerCoordinator.swift", form: #"var saysWithdrawn: @MainActor (String) -> Void = { Logger.player.notice("OPEN withdrawn: its server left, item="#,
                 promise: "the log says why an open went away"),
            Wire(path: "Sources/ViewModels/PlayerViewModel+Sync.swift", form: #"static func writeHeld(_ origin: SyncOrigin, _ itemId: String, _ reason: String) { Logger.player.notice("SYNC held origin="#,
                 promise: "the log says why a stand was not written"),
            Wire(path: "Sources/ViewModels/PlayerViewModel.swift", form: "= PlayerViewModel.writeHeld",
                 promise: "the app's player writes that line itself"),
            Wire(path: "Sources/AppSession.swift", form: "fetch: { [unowned self] in try await chapterDetail($0) }",
                 promise: "the rows of chapter entries read a downloaded book from the device"),
            Wire(path: "Sources/ViewModels/SharedRows.swift", form: "feedDuration: {",
                 promise: "an episode heard to its end leaves Continue by its feed's duration"),
            Wire(path: "Sources/ViewModels/SharedRows.swift", form: "episodeIsFollowed: { episodeIsFollowed($0, feeds: feeds, owned: owned) }",
                 promise: "Continue asks who follows an episode's show at one place"),
            Wire(path: "Sources/Views/BookFeaturedCard.swift", form: "await AppSession.shared.bookChapters.learn(entry.id)",
                 promise: "the large card reads the chapters the player counts"),
            Wire(path: "Sources/Views/BookFeaturedCard.swift", form: ".onChange(of: playerCoordinator.activeItem?.id) { recomputeChapter() }",
                 promise: "the large card asks again after a switch of the title"),
            Wire(path: "Sources/Views/BookFeaturedCard.swift", form: "if let model = playerCoordinator.viewModel, model.item?.id == entry.id { PlayingChapterLine(model: model)",
                 promise: "only the card of the playing book watches the player"),
            Wire(path: "Sources/Views/BookFeaturedCard.swift", form: "PlayingChapterLine(",
                 promise: "one place builds the line that watches the player"),
            Wire(path: "Sources/Views/BookFeaturedCard.swift", form: "private struct PlayingChapterLine: View { let model: PlayerViewModel @State private var title: String?",
                 promise: "the watching line does not observe the whole player"),
            Wire(path: "Sources/Views/BookFeaturedCard.swift", form: ".onReceive(model.$currentChapter)",
                 promise: "the watching line hears the chapter, not every tick"),
            Wire(path: "Sources/Views/BookGridComponents.swift", form: "known: entry.progress?.currentTime",
                 promise: "a book's card hands its stand to the chain"),
            Wire(path: "Sources/Views/TabContentLayout.swift", form: "ListeningStore.storedEntry(",
                 promise: "the catalogue's menu reads the entry through its one reader"),
            Wire(path: "Sources/Models/ListeningStore.swift", form: #"if grew { Logger.library.notice("STAND write kept after a failed read"#,
                 promise: "a kept write is said when the count grew, not at every tick"),
            Wire(path: "Sources/Views/HomeView.swift", form: "writeWidgetRows(continueMoments: books + episodesShown, episodeProgress: episodeProgress)",
                 promise: "the widget's rows are the ones Start shows"),
            Wire(path: "Sources/Views/HomeView.swift", form: "ContinueRowsWriter.write(rows, passAtMs: passAtMs)",
                 promise: "Start hands the writer the moment of its pass"),
            Wire(path: "Sources/Views/HomeView.swift", form: "let all = listenAgain(limit: Int.max).entries",
                 promise: "the row Listen Again reads the one reading"),
            Wire(path: "Sources/Views/HomeView.swift", form: "let again = listenAgain(limit: Self.widgetListenAgainLimit)",
                 promise: "the widget's rows read Listen Again where the row reads it"),
            Wire(path: "Sources/Views/HomeView.swift", form: "let entries = listenAgainShown",
                 promise: "the row Listen Again draws what that reading gave"),
            Wire(path: "Sources/Providers/ServerLeaving.swift", form: ".endPlayback(ownedBy: owns, replaced: replaced) await ContinueRowsWriter.forgetServer(owns, allRows: allRows)",
                 promise: "the player of a server that left ends before its rows go, so it writes none back"),
            Wire(path: "LiveActivityWidget/ContinueListeningWidget.swift", form: "WidgetRows.shown(WidgetRows.withTitle(of: entry.snapshot, at: entry.date, in: entry.homeRows, passAtMs: entry.passAtMs), layout: entry.layout, accessibilitySize: dynamicTypeSize.isAccessibilitySize)",
                 promise: "the widget picks its rows by the rule, the playing title among them, for its layout and type size"),
            Wire(path: "LiveActivityWidget/ContinueListeningWidget.swift", form: "ContinueFace.of(showsRowsAtThisSize: isWide, hasRows: !rows.isEmpty, hasSnapshot: entry.snapshot != nil)",
                 promise: "the widget decides its face by the rule"),
            Wire(path: "LiveActivityWidget/ContinueListeningWidget.swift", form: "case .systemMedium, .systemLarge: medium(snapshot, line)",
                 promise: "the large widget without rows shows the one title"),
            Wire(path: "LiveActivityWidget/ContinueListeningWidget.swift", form: "Link(destination: ResumeLink.url(itemId: row.itemId))",
                 promise: "a row opens its own title"),
            Wire(path: "LiveActivityWidget/ContinueListeningWidget.swift", form: "resumeButton(itemId: row.itemId)",
                 promise: "a row's button continues its own title"),
            Wire(path: "LiveActivityWidget/ContinueListeningWidget.swift", form: "Button(intent: ResumeListeningIntent(itemId: itemId))",
                 promise: "the button continues the title it was given"),
            Wire(path: "LiveActivityWidget/ContinueListeningWidget.swift", form: "WidgetCovers.images(.continueRows, named:",
                 promise: "the covers of the rows come from where the app left them"),
            Wire(path: "LiveActivityWidget/ContinueListeningWidget.swift", form: "rowDetail(row, compact: compact)",
                 promise: "every size says who made a title nobody started"),
            Wire(path: "LiveActivityWidget/ContinueListeningWidget.swift", form: "row.detail(compact: compact)",
                 promise: "the line under a title comes from the rule"),
            Wire(path: "LiveActivityWidget/ContinueListeningWidget.swift", form: ".fixedSize(horizontal: subtitle != nil, vertical: false)",
                 promise: "the time left is not cut off beside a long name"),
            Wire(path: "LiveActivityWidget/ContinueListeningWidget.swift", form: #"Text(verbatim: " · ") .fixedSize() .accessibilityHidden(true)"#,
                 promise: "VoiceOver leaves out the mark between name and time"),
            Wire(path: "LiveActivityWidget/ContinueListeningWidget.swift", form: "if row.showsProgress { bar(row.fraction",
                 promise: "a title nobody started draws no bar"),
            Wire(path: "LiveActivityWidget/ContinueListeningWidget.swift", form: "HStack(alignment: .firstTextBaseline, spacing: 4) { rowKind(row) Text(row.title)",
                 promise: "every row shows its kind before its title"),
            Wire(path: "LiveActivityWidget/ContinueListeningWidget.swift", form: "Image(systemName: kind.systemImage) .font(.caption2) .foregroundStyle(.secondary) .accessibilityLabel(Text(verbatim: kind.label))",
                 promise: "the kind of a row draws and reads what the app's mark does"),
            Wire(path: "Sources/Views/KindGlyph.swift", form: "Image(systemName: kind.systemImage)",
                 promise: "the app's mark draws the symbol the widget draws"),
            Wire(path: "Sources/Views/KindGlyph.swift", form: ".accessibilityLabel(Text(verbatim: kind.label))",
                 promise: "the app's mark reads the name the widget reads"),
            Wire(path: "LiveActivityWidget/ContinueListeningWidget.swift", form: #"kind: "ContinueListeningWidget", intent: ContinueWidgetSettings.self"#,
                 promise: "a placed widget keeps its kind and its settings"),
            Wire(path: "LiveActivityWidget/ContinueListeningWidget.swift", form: ".supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .accessoryRectangular, .accessoryCircular])",
                 promise: "a placed widget keeps its size"),
            Wire(path: "LiveActivityWidget/ContinueListeningWidget.swift", form: "settings.layout(large: context.family == .systemLarge)",
                 promise: "the widget reads its settings for its size"),
            Wire(path: "Sources/Models/WidgetShared.swift", form: "When(widgetFamily: .equalTo, .systemLarge)",
                 promise: "the large widget has settings of its own"),
            Wire(path: "Sources/Models/WidgetShared.swift", form: "When(widgetFamily: .equalTo, .systemMedium)",
                 promise: "the medium widget has settings of its own"),
        ]

        @Test("the surface asks its rule", arguments: wires)
        func theWireHolds(_ wire: Wire) throws {
            let file = try Tree.shared.file(wire.path)
            let cut = TreeFile(path: wire.path, text: file.squeezed.replacingOccurrences(of: wire.form, with: "fixed"))
            Fence.eachFile([file], offenders: [cut]) { file in
                let found = count(wire.form, in: file.squeezed)
                return found == wire.times ? [] : ["\(wire.form) stands \(found) times: \(wire.promise)"]
            }
        }
    }

    /// Forms that were taken out for a reason and must not come back, or that
    /// one file must not hold.
    @Suite struct ListeningGoneFenceTests {
        struct Gone: Sendable, CustomTestStringConvertible {
            let form: String
            /// The one file that must not hold it; nil is all that ship.
            var within: String?
            /// Files that hold it rightly, each with its reason.
            var allowed: [String: String] = [:]
            let reason: String

            var testDescription: String { form }
        }

        static let gone: [Gone] = [
            Gone(form: "while let self", allowed: ["Sources/Networking/FileDownloader.swift": "the watch over silent hosts lives as long as its downloader"],
                 reason: "a loop that binds its model holds it through every sleep"),
            Gone(form: "nationalCountryName", reason: "a value nobody read"),
            Gone(form: "radioNationalCountryName", reason: "a setting nobody read"),
            Gone(form: "listKey: AppStorageKeys.blockedFeedKeys) premiumTouched = true", reason: "a blocked feed is announced as such"),
            Gone(form: "try? fm.removeItem(at: entry.url) total -= entry.size evicted += 1", reason: "a sweep counts what it removed"),
            Gone(form: "library.delete(id: library.entries[index].id)", reason: "a deletion takes the ids before the first one goes"),
            Gone(form: "podcastUnsubscribe(subs.shows[index])", reason: "an unsubscribe takes the shows before the first one goes"),
            Gone(form: "atMs: now * 1000", reason: "an own stand is stamped past everything seen of its title"),
            Gone(form: "shouldDropQueuedUpdate", reason: "one rule decides about a waiting stand"),
            Gone(form: "viewModel?.seek(", reason: "a jump after an open goes through the open's door"),
            Gone(form: "loaded = merged.count > seed.count", reason: "the live row is loaded once its search answered, also with nothing new"),
            Gone(form: "static func picks(",
                 allowed: ["Sources/ViewModels/FreeCatalogLoader.swift": "the picks of the archive's popular list",
                           "Sources/Models/RediscoverSections.swift": "the picks of the rediscover rows"],
                 reason: "the picks of a routine have one reader, and this was not it"),
            Gone(form: "FeaturedChapterCache", reason: "the large card asks the chapter source"),
            Gone(form: "_ = newestFirst", within: "Sources/Models/PodcastWorkOrder.swift", reason: "a value nobody read"),
            Gone(form: "_ = position", within: "Sources/Views/Podcasts/PodcastHelpers.swift", reason: "a value nobody read"),
            Gone(form: "enum Host", within: "Sources/Views/Radio/RadioComponents.swift", reason: "a type nobody named"),
            Gone(form: "kind.systemImage", within: "LiveActivityWidget/PodcastUpNextWidget.swift", reason: "Up Next holds one kind and draws no mark"),
            Gone(form: "rowKind(", within: "LiveActivityWidget/PodcastUpNextWidget.swift", reason: "Up Next holds one kind and draws no mark"),
        ]

        @Test("a form that was taken out stays out", arguments: gone)
        func theFormIsGone(_ gone: Gone) throws {
            let files = try gone.within.map { [try Tree.shared.file($0)] } ?? Tree.shared.shipped()
            // The form elsewhere, and a file that needs its exception no longer.
            let offenders = [TreeFile(path: gone.within ?? "Sources/Views/Stranger.swift", text: gone.form)]
                + gone.allowed.keys.sorted().map { TreeFile(path: $0, text: "") }
            Fence.wholeSet(files, offenders: offenders) { files in
                let holders = Set(files.filter { $0.squeezed.contains(gone.form) }.map(\.path))
                return holders.symmetricDifference(gone.allowed.keys).sorted()
                    .map { "\($0) holds \(gone.form) against its table: \(gone.reason)" }
            }
        }
    }

    /// Who reads and writes the listening state outside its store.
    @Suite struct ListeningStateFenceTests {
        static let player = "Sources/ViewModels/PlayerViewModel.swift"

        /// Functions that stop playing without a halt, and why.
        static let ownWay = [
            "pause": "the pause records and marks its stand itself",
            "stop": "the stop records its stand itself",
            "finishBook": "the end writes the finished mark",
            "playAgainAfterTheEnd": "nothing could be built after the end, so nothing was heard and the written stand holds",
        ]

        static func unowedHalts(_ file: TreeFile) -> [String] {
            let all = functions(of: file)
            let idle = ownWay.keys.sorted().filter { name in !all.contains { $0.name == name && $0.body.contains(" isPlaying = false") } }
            return idle.map { "\($0) stops no playing and needs no exception" } + all.compactMap { function in
                guard ownWay[function.name] == nil, let stop = function.body.range(of: " isPlaying = false") else { return nil }
                guard let halt = function.body.range(of: "haltedWhilePlaying()"), halt.lowerBound < stop.lowerBound else {
                    return "\(function.name) stops playing without owing its stand"
                }
                return nil
            }
        }

        @Test("whatever ends the playing records the stand and owes it to the server first")
        func everyHaltOwesItsStand() throws {
            let file = try Tree.shared.file(Self.player)
            Fence.eachFile([file], offenders: [
                file.replacing("        haltedWhilePlaying()\n", with: ""),
                TreeFile(path: Self.player, text: "    func ends() {\n        isPlaying = false\n        haltedWhilePlaying()\n    }"),
            ], rule: Self.unowedHalts)
        }

        static let runner = "Sources/Networking/PlaybackClaimSync.swift"

        @Test("the runner of the claims names no store, only its carrier")
        func theRunnerNamesNoStore() throws {
            let forms = ["NSUbiquitousKeyValueStore", "UserChoiceCloudStore", "cloud.", "dictionaryRepresentation", "playbackClaim."]
            try Fence.eachFile([Tree.shared.file(Self.runner)], offenders: forms.map { TreeFile(path: Self.runner, text: $0) }) { file in
                forms.filter { file.code.contains($0) }.map { "names \($0)" }
            }
        }

        /// The readers of the flushed entry outside the store: each tells it
        /// apart from the backup.
        static let flushedReaders = [
            "Sources/ViewModels/LibraryViewModel.swift": "the row Continue asks whether the flushed entry says started",
            "Sources/ViewModels/PlayerViewModel.swift": "the start of the player weighs the flushed entry against the server",
            "Sources/ViewModels/PlayerViewModel+Sync.swift": "the guard against its own echo knows the flushed time",
            "Sources/Networking/SyncQueue.swift": "a flush tells the stand it sent itself from another device's",
            "Sources/Providers/SubsonicProvider.swift": "a write held at the open tells the bookmark this device sent itself from another device's",
            "Sources/Views/BookProgressReport.swift": "the report names the backup and the flushed entry apart",
            "Sources/Storage/OldStands.swift": "the moment of an old place is the later one of the place kept and the place sent",
        ]

        static func entryReaders(_ files: [TreeFile]) -> [String] {
            let outside = files.filter { $0.path != "Sources/Models/ListeningStore.swift" }
            let both = outside.filter {
                $0.squeezed.replacingOccurrences(of: "(", with: "").contains("?? ListeningStore.flushed")
            }.map { "\($0.path) reads the backup, else the flushed entry, on its own" }
            let readers = Set(outside.filter { $0.code.contains("ListeningStore.flushed(") }.map(\.path))
            return both + readers.symmetricDifference(flushedReaders.keys).sorted().map { "\($0) reads the flushed entry, or no longer does" }
        }

        @Test("the stored entry of a title is read in one place; who reads the flushed one alone is named")
        func oneReaderOfTheEntry() throws {
            try Fence.wholeSet(Tree.shared.sources(), offenders: [
                TreeFile(path: "Sources/Views/Stranger.swift", text: "let entry = ListeningStore.backup(id) ?? (ListeningStore.flushed(id))"),
                TreeFile(path: "Sources/Views/Stranger.swift", text: "let entry = ListeningStore.flushed(id)"),
            ], rule: Self.entryReaders)
        }

        /// The calls that write a heard place without saying who heard it.
        static func placesWithoutAPerson(_ file: TreeFile) -> [String] {
            file.code.components(separatedBy: "ListeningStore.record(").dropFirst().compactMap { rest in
                var depth = 1
                let call = rest.prefix { character in
                    depth += character == "(" ? 1 : character == ")" ? -1 : 0
                    return depth > 0
                }
                return call.contains("person:") ? nil : "\(file.name) writes a place and names nobody: \(call.prefix(40))"
            }
        }

        /// A person left out is no fault the compiler or the app shows: the
        /// place goes out without a name and the next device asks the server.
        @Test("whoever writes a heard place says who heard it")
        func everyPlaceNamesItsPerson() throws {
            Fence.eachFile(try Tree.shared.sources(), offenders: [
                TreeFile(path: "Sources/ViewModels/Stranger.swift", text: "ListeningStore.record(id, position: at(1), duration: 2, atMs: 3, epoch: nil)"),
            ], rule: Self.placesWithoutAPerson)
        }

        static let store = "Sources/Models/ListeningStore.swift"

        /// The race needs two threads, so the shape is held: the epoch moves
        /// and is asked inside the lock of the stock.
        static func epochOutsideTheLock(_ file: TreeFile) -> [String] {
            let all = functions(of: file)
            func breaks(_ name: String, _ asked: String) -> [String] {
                let bodies = all.filter { $0.name == name && (name == "replaceForNewOwner" || $0.body.contains("epoch: Int?")) }
                guard !bodies.isEmpty else { return ["\(name) is gone"] }
                return bodies.filter { function in
                    guard let lock = function.body.range(of: "withStock(defaults)") else { return true }
                    return !function.body[lock.upperBound...].contains(asked)
                }.map { _ in "\(name) handles the epoch outside the lock of the stock" }
            }
            return breaks("replaceForNewOwner", "ownerEpochs.withLock") + ["record", "store", "merge"].flatMap { breaks($0, "holds(epoch") }
        }

        @Test("a change of the account moves the epoch in the lock every write asks it in")
        func theEpochLivesInTheStocksLock() throws {
            let file = try Tree.shared.file(Self.store)
            Fence.eachFile([file], offenders: [
                file.replacing("holds(epoch", with: "ignores(epoch"),
                file.replacing("ownerEpochs.withLock", with: "ownerEpochs.later"),
            ], rule: Self.epochOutsideTheLock)
        }

        static let gpodder = "Sources/Networking/GPodderSync.swift"

        /// The round of the episode actions writes for the account it began
        /// under: a change of the account while the server answers leaves it
        /// writing nothing into the next one's stock.
        static func roundWithoutItsEpoch(_ file: TreeFile) -> [String] {
            guard let round = file.declaration("func syncEpisodeActions(") else { return ["the round of the episode actions is gone"] }
            var out: [String] = []
            if let taken = round.range(of: "let epoch = ListeningStore.ownerEpoch()"),
               let asked = round.range(of: "client.episodeActions("), taken.lowerBound < asked.lowerBound {} else {
                out.append("the round takes its epoch after the network, or not at all")
            }
            if count("ListeningStore.ownerEpoch()\n", in: round) != 1 { out.append("the round takes a second epoch") }
            out += ["ListeningStore.store(", "ListeningStore.storeMark(", "ListeningStore.record("].filter { file.code.contains($0) }.map { "writes with \($0) past the merge" }
            let merges = file.code.components(separatedBy: "ListeningStore.merge(").dropFirst()
            if merges.isEmpty { out.append("the round merges nothing") }
            return out + merges.filter { !$0.hasPrefix("play.guid, epoch: epoch, in: settings())") }.map { _ in "merges without the epoch or the store of the round" }
        }

        @Test("a round with gpodder writes into the stock of the account it began under")
        func theRoundWithGpodderKeepsItsEpoch() throws {
            let file = try Tree.shared.file(Self.gpodder)
            let taken = "        let epoch = ListeningStore.ownerEpoch()\n"
            Fence.eachFile([file], offenders: [
                file.replacing(taken, with: "").replacing("        let followed = Set(", with: taken + "        let followed = Set("),
                file.replacing(taken, with: ""),
                file.replacing("ListeningStore.merge(play.guid, epoch: epoch, in: settings())", with: "ListeningStore.merge(play.guid, in: settings())"),
                file.replacing("ListeningStore.merge(play.guid, epoch: epoch, in: settings())", with: "ListeningStore.store(play.guid, epoch: epoch, in: settings())"),
                file.replacing("ListeningStore.merge(play.guid, epoch: epoch, in: settings())", with: "ListeningStore.merge(play.guid, epoch: epoch)"),
                file.replacing("            for play in plays {\n", with: "            let epoch = ListeningStore.ownerEpoch()\n            for play in plays {\n"),
            ], rule: Self.roundWithoutItsEpoch)
        }

        @Test("the rows of the Continue widget have one writer")
        func theRowsHaveOneWriter() throws {
            let writer = "Sources/Providers/ContinueRowsWriter.swift"
            try Fence.eachFile(Tree.shared.shipped(), offenders: [
                TreeFile(path: "Sources/Views/Stranger.swift", text: "_ = ContinueRows(rows: [], passAtMs: nil).save()"),
            ]) { file in
                file.path != writer && file.code.contains("ContinueRows(rows:") ? ["writes the rows of the widget"] : []
            }
        }

        /// The surfaces that open a title and jump inside it.
        static let jumpers: [String: (times: Int, reason: String)] = [
            "Sources/ViewModels/SharedRows.swift": (1, "an album or a server list from one of its songs, for the album page and the car"),
            "Sources/Views/BookDetailScreen.swift": (1, "a chapter of a book that is not the session's"),
            "Sources/Views/CatalogSourcePage.swift": (1, "a part of a catalogue series"),
            "Sources/Views/Podcasts/PodcastEpisodeDetailView.swift": (1, "a chapter of an episode"),
        ]

        @Test("the surfaces that open a title and jump in it are the named ones")
        func everySurfaceTakesTheOneDoor() throws {
            func strangers(_ files: [TreeFile]) -> [String] {
                let found = Dictionary(uniqueKeysWithValues: files.filter { $0.path != "Sources/ViewModels/PlayerCoordinator.swift" }
                    .map { ($0.path, count("thenSeekTo:", in: $0.code)) }).filter { $0.value > 0 }
                return Set(found.keys).union(Self.jumpers.keys).sorted()
                    .filter { found[$0] != Self.jumpers[$0]?.times }.map { "\($0) opens and jumps \(found[$0] ?? 0) times" }
            }
            try Fence.wholeSet(Tree.shared.sources(), offenders: [
                TreeFile(path: "Sources/Views/Stranger.swift", text: "coordinator.open(item: item, thenSeekTo: 5)"),
            ], rule: strangers)
        }
    }

    /// The addresses of the servers whose titles stand in the widget's rows:
    /// who stores a new one asks the provider first, which forgets the rows
    /// of the former server.
    @Suite struct ServerAddressFenceTests {
        static let writers: [String: (path: String, provider: String)] = [
            "subsonicServerURLValue": ("Sources/Views/SubsonicSourceView.swift", "SubsonicProvider"),
            "jellyfinServerURLValue": ("Sources/Views/JellyfinSourceView.swift", "JellyfinProvider"),
        ]
        /// Writers without a former server in the rows. `GPodderSync` stores
        /// the same server again, only without the login in its address.
        static let others = [
            "subsonicServerURLValue": ["Sources/UITestSeed.swift"],
            "gpodderServerURLValue": ["Sources/Views/GPodderSettingsView.swift", "Sources/Networking/GPodderSync.swift"],
        ]

        static func findings(_ files: [TreeFile]) -> [String] {
            var stored: Set<String> = []
            var out: [String] = []
            for file in files {
                let one = findings(file)
                stored.formUnion(one.stored)
                out += one.wrong.map { "\(file.path) \($0)" }
            }
            let table = Set(writers.map { "\($1.path) \($0)" }
                            + others.flatMap { key, paths in paths.map { "\($0) \(key)" } })
            return out + table.subtracting(stored).sorted().map { "\($0) is stored there no longer" }
        }

        private static func findings(_ file: TreeFile) -> (stored: [String], wrong: [String]) {
            var stored: [String] = []
            let pieces = file.squeezed.components(separatedBy: "ServerURLValue = ")
            let wrong: [String] = pieces.dropLast().compactMap { before in
                let key = String(before.reversed().prefix { $0.isLetter }.reversed()) + "ServerURLValue"
                guard before.dropLast(key.count - "ServerURLValue".count).hasSuffix("AppStorageKeys.") else { return nil }
                stored.append("\(file.path) \(key)")
                if others[key]?.contains(file.path) == true { return nil }
                guard let writer = writers[key], writer.path == file.path else { return "stores \(key), which another file owns" }
                let asked = "\(writer.provider).forgetAccessOnSwitch(to: address, user: newUser)"
                return before.suffix(200).contains(asked) ? nil : "stores \(key) without \(asked) right before"
            }
            return (stored, wrong)
        }

        @Test("a new server address is stored after the former server is forgotten, by one file per server")
        func anAddressWriterForgetsTheFormerServer() throws {
            let files = try Tree.shared.sources()
            var offenders = [TreeFile(path: "Sources/Views/Stranger.swift", text: "AppStorageKeys.subsonicServerURLValue = address")]
            offenders += try Self.writers.values.map { try files.at($0.path).replacing("forgetAccessOnSwitch(", with: "ignore(") }
            offenders.append(TreeFile(path: "Sources/Views/GPodderSettingsView.swift", text: ""))
            Fence.wholeSet(files, offenders: offenders) { Self.findings($0) }
        }
    }

    /// The name of a type is no reason a person or a log can use.
    @Suite struct BlindReasonFenceTests {
        /// String(describing: type(of: x)), String(reflecting: type(of: x))
        /// and the interpolation of type(of: x).
        static let shape = Pattern(#"(?:String\s*\(\s*(?:describing|reflecting)\s*:|\\\()\s*type\s*\(\s*of\s*:"#)

        static let stock = [
            "Sources/Models/FailureReason.swift": "the rule itself, the last way out for an error of Swift",
            "Sources/Networking/CloudZoneDatabase.swift": "translated into an own case of the transport, no reason in a log",
            "Sources/ViewModels/GlobalSearchModel.swift": "the name of a search source for one log line, never a sentence on a surface",
        ]

        static func findings(_ files: [TreeFile]) -> [String] {
            var found: [String: Int] = [:]
            for file in files {
                let hits = shape.count(in: file.code)
                if hits > 0 { found[file.path] = hits }
            }
            return Set(found.keys).union(stock.keys).sorted()
                .filter { found[$0] != (stock[$0] == nil ? nil : 1) }.map { "\($0) falls back to the type name \(found[$0] ?? 0) times" }
        }

        @Test("a reason falls back to the name of a type only where that is reasoned")
        func theBlindFallbackIsReasoned() throws {
            let path = "Sources/Views/Stranger.swift"
            try Fence.wholeSet(Tree.shared.sources(), offenders: [
                "String(describing: type(of: error))", "String(reflecting: type(of: fault))",
                #"let name = "\(type(of: whatever))""#, "String(describing:\n            type(of: provider))",
            ].map { TreeFile(path: path, text: $0) }, rule: Self.findings)
        }

        @Test("a question about a type, the error itself and a comment are no fallback")
        func whatIsNoFallback() throws {
            for text in ["type(of: error) is NSError.Type", "String(describing: error)",
                         "        // at the very last: String(describing: type(of: error))"] {
                let file = TreeFile(path: "Sources/Views/Stranger.swift", text: text)
                let found = Self.findings([file]), without = Self.findings([])
                #expect(found == without, "\(text) counts as a fallback")
            }
        }
    }

    /// The places of a user who left a server and their last titles, the one
    /// that waits and the one heard last, change hands together: one door
    /// without the other names a title to the next user, or never gives it
    /// back.
    @Suite struct LastTitlesHandsFenceTests {
        private static let doors = [(places: #"\btake\(from:"#, title: "takeLastTitles(from:"),
                                    (places: #"(HeldStands\(defaults: AppStorageKeys\.store\)|\bplaces)\.settle\(\)"#, title: ".settleLastTitles()")]

        @Test("wherever the places of a user change hands, the last titles do right before")
        func theTitlesGoWithThePlaces() throws {
            let taken = TreeFile(path: "Sources/Providers/X.swift", text: "HeldStands(defaults: AppStorageKeys.store).take(from: leaving, playing: nil)")
            let settled = TreeFile(path: "Sources/ViewModels/X.swift", text: "places.settle()")
            // Where the functions themselves stand.
            func isCall(_ line: Substring) -> Bool { !line.contains("func ") }
            try Fence.eachFile(Tree.shared.sources(), offenders: [taken, settled]) { file in
                let lines = file.codeLines.filter(isCall)
                return Self.doors.flatMap { door -> [String] in
                    lines.indices.filter { index -> Bool in
                        guard lines[index].range(of: door.places, options: .regularExpression) != nil else { return false }
                        return !lines[max(0, index - 4)..<index].contains { $0.contains(door.title) }
                    }.map { "without \(door.title) before it: \(lines[$0])" }
                }
            }
        }
    }
}
