// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// What must not be done past its one door: play on, turn a chapter,
    /// ask for the form of a title, read a stored place, set an audio mix,
    /// write a stand. Each rule reads the whole tree.
    @Suite struct PlayerDoorsFenceTests {
        private static func planted(_ text: String, at path: String = "Sources/Views/Planted.swift") -> TreeFile {
            TreeFile(path: path, text: text)
        }

        /// How often a form stands in the code, by file.
        private static func counts(of form: String, in files: [TreeFile]) -> [String: Int] {
            var found: [String: Int] = [:]
            for file in files {
                let count = file.squeezed.components(separatedBy: form).count - 1
                if count > 0 { found[file.name, default: 0] += count }
            }
            return found
        }

        /// The text of a function from its head to the brace that closes it.
        private static func body(of head: String, in squeezed: String) -> String? {
            guard let start = squeezed.range(of: head) else { return nil }
            var depth = 0
            var opened = false
            for index in squeezed[start.lowerBound...].indices {
                switch squeezed[index] {
                case "{": depth += 1; opened = true
                case "}": depth -= 1
                default: continue
                }
                if opened, depth == 0 { return String(squeezed[start.lowerBound...index]) }
            }
            return nil
        }

        // MARK: - One form, counted per file

        struct Door: Sendable, CustomTestStringConvertible {
            let rule: String
            let form: String
            /// Who may, and how often. Empty: nobody.
            let holders: [String: Int]
            var testDescription: String { rule }
        }

        static let doors: [Door] = [
            Door(rule: "the audio mix is set only by the sound tap", form: ".audioMix = ", holders: ["SoundTap.swift": 1]),
            Door(rule: "arrivals join Up Next through one door", form: ".addArrivals(", holders: ["UpNextArrivals.swift": 1]),
            Door(rule: "a followed show meets a fresh feed in four ways", form: "PodcastIdentity.merge(", holders: ["PodcastSubscriptions.swift": 4]),
            Door(rule: "every such way hands its arrivals over", form: "UpNextArrivals.take(",
                 holders: ["PodcastSubscriptions.swift": 4, "ABSPodcastProvider.swift": 1]),
            Door(rule: "the known episodes of a server's shows move in one place", form: "known.adopt(", holders: ["ABSPodcastProvider.swift": 1]),
            Door(rule: "whether music is meant is asked of the music rule: Subsonic", form: "ItemNamespace.isSubsonic(", holders: ["MusicSourceRule.swift": 1]),
            Door(rule: "whether music is meant is asked of the music rule: Jellyfin", form: "ItemNamespace.isJellyfin(", holders: ["MusicSourceRule.swift": 1]),
            Door(rule: "a stored place is named by its store: local", form: "AppStorageKeys.localPosition(", holders: ["ListeningStore.swift": 3]),
            Door(rule: "a stored place is named by its store: flushed", form: "AppStorageKeys.flushedPosition(", holders: ["ListeningStore.swift": 2]),
            Door(rule: "the prefix of a local place is spelled where it is defined or classified", form: "\"localPosition.",
                 holders: ["AppStorageKeys.swift": 1, "DerivedStores.swift": 1, "UserChoiceSync.swift": 1]),
            Door(rule: "the prefix of a flushed place is spelled where it is defined or classified", form: "\"flushedPosition.",
                 holders: ["AppStorageKeys.swift": 1, "UserChoiceSync.swift": 1]),
            Door(rule: "a bare song id names no server and asks none", form: "musicProvider(for: songId)", holders: [:]),
            Door(rule: "whether a server keeps the place is asked of serverPlace, the capability names Audiobookshelf's own reconcile",
                 form: ".contains(.progressSync)", holders: ["PlayerViewModel+Sync.swift": 3, "AudioProvider.swift": 1]),
            Door(rule: "the bar does not dip away while a title changes", form: "miniPlayerSwapOffset", holders: [:]),
            Door(rule: "a hanging open leaves the bar alive", form: ".takesInput(miniContent", holders: [:]),
            Door(rule: "a link reaches the door checked", form: "pendingItemId = ResumeLink.itemId(in: url)", holders: [:]),
            Door(rule: "a failed open speaks in the channel, no line of the library's own", form: "playerCoordinator.loadError", holders: [:]),
            Door(rule: "the log of the notices stays on the device", form: "PlaybackNotices.documentName", holders: [:]),
            Door(rule: "the player's bar carries no ticks of the chapters", form: "chapter.start / viewModel.duration", holders: [:]),
            Door(rule: "a queue is built in one place, and the player's property lets the one before go", form: "AVQueuePlayer(", holders: ["PlayerViewModel.swift": 1]),
            Door(rule: "what an item still asks ends in one place", form: ".cancelLoading(", holders: ["PlayerViewModel.swift": 1]),
            Door(rule: "the change of a stream's access is judged in one place", form: "StreamAccess.changed(", holders: ["PlayerViewModel.swift": 1]),
        ]

        @Test("what has one door is not done past it", arguments: doors)
        func onlyThroughTheDoor(door: Door) throws {
            try Fence.wholeSet(try Tree.shared.shipped(), offenders: [Self.planted("let x = \(door.form)next")]) { files in
                StockDrift.findings(counts: Self.counts(of: door.form, in: files), stock: door.holders)
            }
        }

        // MARK: - Playing on

        /// The calls that may start at once, with the reason: every other
        /// way to play on asks the sync first.
        static let playStock: [String: (count: Int, reason: String)] = [
            "PlayerViewModel.swift": (1, "the end of playWithServerCheck, after the check"),
            "BookDetailScreen.swift": (1, "the deliberate jump to the start"),
            "BookmarkMeasure.swift": (1, "an AVAudioPlayer of a measuring surface, not the player"),
        ]

        private static func playCalls(in file: TreeFile) -> Int {
            guard file.code.contains("play(") else { return 0 }
            var count = file.code.matches(of: #/[A-Za-z_][A-Za-z0-9_]*\??\.play\((?:caller:[^)]*)?\)/#).count
            // Inside the model the call carries no receiver.
            if file.name.hasPrefix("PlayerViewModel") {
                count += file.code.matches(of: #/(?:^|[^A-Za-z0-9_.])(func )?play\((?:caller:[^)]*)?\)/#).filter { $0.output.1 == nil }.count
            }
            return count
        }

        @Test("every way to play on asks the sync first; only a start over starts at once")
        func everyWayToPlayOnAsksFirst() throws {
            try Fence.wholeSet(try Tree.shared.shipped(), offenders: [
                Self.planted("model.play()"),
                Self.planted("started?.play(caller: \"x\")"),
                Self.planted("func more() { play() }", at: "Sources/ViewModels/PlayerViewModel+Planted.swift"),
            ]) { files in
                var found: [String: Int] = [:]
                for file in files {
                    let count = Self.playCalls(in: file)
                    if count > 0 { found[file.name, default: 0] += count }
                }
                var out = StockDrift.findings(counts: found, stock: Self.playStock.mapValues(\.count))
                let end = "play(caller: caller) if asksTheServer { keepAskingUntilAnswered(after: reconcile) } }"
                if Self.counts(of: end, in: files) != ["PlayerViewModel.swift": 1] {
                    out.append("the one bare call is not the end of playWithServerCheck")
                }
                return out
            }
        }

        /// After a deadline a stream with a sign-in would be built at an
        /// address whose end was not asked.
        @Test("a wait for a plan has no deadline")
        func aPlanIsWaitedForWithoutADeadline() throws {
            let files = try Tree.shared.files([Self.player, "Sources/ViewModels/StreamPlanner.swift"])
            Fence.eachFile(files, offenders: files.map { $0.appending("\nawait planner.plan(url, within: 5)\n") }) { file in
                file.code.contains("within:") ? ["a wait with a deadline"] : []
            }
        }

        // MARK: - The views

        @Test("no view turns a chapter past stepTitle")
        func noViewTurnsAChapter() throws {
            try Fence.eachFile(try Tree.shared.files(in: ["Sources/Views"]), offenders: [
                Self.planted("viewModel.nextChapter()"), Self.planted("coordinator.viewModel?.previousChapter()"),
            ]) { file in
                file.code.matches(of: #/\.(next|previous)Chapter\(\)/#).map { "turns a chapter: \($0.output.0)" }
            }
        }

        /// What still reads the running time of the model directly, with why:
        /// none of it in a body that observes the model.
        static let directTimeReads: [String: (count: Int, reason: String)] = [
            "BookmarksSheet.swift": (1, "an action: the position at the tap, never drawn"),
            "PlayerView.swift": (1, "an action: where a drag of the slider begins"),
        ]

        /// A stored progress is no running time, and a call is the system's
        /// player, not the model.
        private static func timeReads(in file: TreeFile) -> Int {
            guard file.code.contains(".currentTime") else { return 0 }
            return file.code.matches(of: #/(\w+)\??\.currentTime(?![A-Za-z0-9_(])/#)
                .filter { !$0.output.1.lowercased().hasSuffix("progress") }
                .count
        }

        @Test("the views read the running time only through the clock")
        func theViewsReadTheClock() throws {
            try Fence.wholeSet(try Tree.shared.files(in: ["Sources/Views"]), offenders: [
                Self.planted("let t = player.currentTime"), Self.planted("let t = model?.currentTime ?? 0"),
            ]) { files in
                var found: [String: Int] = [:]
                for file in files {
                    let count = Self.timeReads(in: file)
                    if count > 0 { found[file.name, default: 0] += count }
                }
                return StockDrift.findings(counts: found, stock: Self.directTimeReads.mapValues(\.count))
            }
        }

        // MARK: - The form of a title

        /// The files of the player that hold the title and so know its mark.
        static let askingFiles = ["Sources/ViewModels/PlayerViewModel.swift", "Sources/ViewModels/PlayerViewModel+NowPlaying.swift",
                                  "Sources/Views/PlayerView.swift"]

        @Test("the player asks for the form of a title with the mark of its place, never by the id alone")
        func theFormReadsTheMark() throws {
            let path = Self.askingFiles[0]
            try Fence.eachFile(try Tree.shared.files(Self.askingFiles), offenders: [
                Self.planted("let kind = RemoteCommandRule.kind(forItem: item?.id)", at: path),
                Self.planted("let content = PlaybackSkip.content(forItemId: id)", at: path),
                Self.planted("item.map { MediaFamily.isMusicByForm($0.id) }", at: path),
            ]) { file in
                let asks = ["RemoteCommandRule.kind(forItem:", "PlaybackSkip.content(forItemId:", "MediaFamily.isMusicByForm("]
                return file.codeLines.filter { line in
                    asks.contains { line.contains($0) } && !line.contains("markedForm:")
                }.map { "by the id alone: \($0.trimmingCharacters(in: .whitespaces))" }
            }
        }

        // MARK: - The store of places

        @Test("the store of places reads the settings once as a whole and writes no old key")
        func theStoreReadsOnce() throws {
            let store = try Tree.shared.file("Sources/Models/ListeningStore.swift")
            try Fence.eachFile([store], offenders: [
                store.appending("\nlet x = defaults.array(forKey: key)"),
                store.appending("\nlet x = defaults.dictionaryRepresentation()"),
                store.appending("\ndefaults.set(entry, forKey: AppStorageKeys.localPosition(id))"),
                store.appending("\ndefaults.removeObject(forKey: AppStorageKeys.flushedPosition(id))"),
            ]) { file in
                var out = ["array(forKey:", "object(forKey:", "string(forKey:", "data(forKey:"].filter { form in
                    file.code.matches(of: #/(\w+)\(forKey:/#).contains { "\($0.output.0)" == form }
                }.map { "reads a single key: \($0)" }
                let load = Self.body(of: "private static func loadFromDefaults", in: file.squeezed) ?? ""
                if !load.contains("dictionaryRepresentation()") { out.append("the load of the stock does not read the settings") }
                if Self.counts(of: "dictionaryRepresentation()", in: [file]) != [file.name: 1] { out.append("the settings are read more than once") }
                let naming = file.codeLines.filter {
                    $0.contains("AppStorageKeys.localPosition(") || $0.contains("AppStorageKeys.flushedPosition(")
                }
                out += naming.filter { $0.contains(".set(") }.map { "writes an old key: \($0)" }
                let retire = Self.body(of: "static func retireLegacyKeys", in: file.squeezed) ?? ""
                let removals = naming.filter { $0.contains("removeObject(") }
                if removals.count != 2 { out.append("\(removals.count) removals, one per family is right") }
                for removal in removals where !retire.contains(removal.split(whereSeparator: \.isWhitespace).joined(separator: " ")) {
                    out.append("removes an old key outside the retirement: \(removal)")
                }
                return out
            }
        }

        // MARK: - The audio thread

        /// What the loop over one buffer may not hold: a lock, an
        /// allocation, or the state behind the lock.
        static let notOnTheAudioThread = ["withLock", "Mutex", ".state", "SoundChain(", "allocate", "Array(", "[Float]", ".set(", "register("]

        @Test("the loop over an audio buffer takes no lock and allocates nothing")
        func theBufferLoopIsFree() throws {
            let tap = try Tree.shared.file("Sources/Models/SoundTap.swift")
            let read = "let raw = slot.load()"
            try Fence.eachFile([tap], offenders: Self.notOnTheAudioThread.map { tap.replacing(read, with: "\(read); x\($0)") }
                + [tap.replacing(read, with: "let raw = chain"), tap.replacing("slot.noteUsing(raw)", with: "()")]) { file in
                let code = file.squeezed
                guard let start = code.range(of: "process: { tap, numberFrames"),
                      let end = code.range(of: "var tap: MTAudioProcessingTap?", range: start.upperBound..<code.endIndex) else {
                    return ["the loop was not found"]
                }
                let loop = code[start.lowerBound..<end.lowerBound]
                var out = Self.notOnTheAudioThread.filter { loop.contains($0) }.map { "holds \($0)" }
                out += [read, "slot.noteUsing(raw)"].filter { !loop.contains($0) }.map { "does not say \($0)" }
                if !code.contains("address.load(ordering: .acquiring)") { out.append("the slot is not read atomically") }
                return out
            }
        }

        // MARK: - The sync

        @Test("the app does not set the tick of the sync loop")
        func nobodySetsTheTick() throws {
            try Fence.eachFile(try Tree.shared.shipped(), offenders: [Self.planted("model.syncTickSeconds = 1")]) { file in
                file.codeLines.filter {
                    $0.contains("syncTickSeconds") && $0.contains(#/syncTickSeconds\s*=[^=]/#) && !$0.contains("var syncTickSeconds")
                }.map { "sets the tick: \($0.trimmingCharacters(in: .whitespaces))" }
            }
        }

        /// The occasion each call of `syncProgress` names; the follow-up of a
        /// mark hands on the occasion that asked and counts as `forwarded`,
        /// anything else as `?`.
        private static func occasions(in file: TreeFile, known: Set<String>) -> [String: Int] {
            guard file.text.contains("syncProgress(") else { return [:] }
            let code = file.code.replacing(#/func\s+syncProgress\(/#, with: "func declaration(")
            var found: [String: Int] = [:]
            // No word boundary in front: a receiver and its dot are one word
            // to it, and the call would slip through.
            for match in code.matches(of: #/(?:^|[^A-Za-z0-9_])syncProgress\(\s*([^),]*)/#) {
                let argument = match.output.1.trimmingCharacters(in: .whitespacesAndNewlines)
                let name = argument.hasPrefix(".") ? String(argument.dropFirst()) : (argument == "origin" ? "forwarded" : "?")
                found[known.contains(name) || name == "forwarded" ? name : "?", default: 0] += 1
            }
            return found
        }

        @Test("every caller of the sync names its occasion, and every occasion has one caller")
        func everyOccasionHasOneCaller() throws {
            let origins = try Tree.shared.file("Sources/Models/SyncOrigin.swift")
            let known = Set(origins.lines.compactMap { line -> String? in
                let words = line.split(separator: " ")
                return words.count == 2 && words[0] == "case" ? String(words[1]) : nil
            })
            #expect(known.contains("tick") && known.contains("chapterEntry"), "the occasions were not read: \(known.sorted())")
            try Fence.wholeSet(try Tree.shared.shipped(), offenders: [
                Self.planted("Task { await model.syncProgress(\n    .pause) }"),
                Self.planted("await syncProgress(someOrigin)"),
                Self.planted("Task { await syncProgress(force: true, restoredAt: 1) }"),
            ]) { files in
                var found: [String: Int] = [:]
                for file in files { found.merge(Self.occasions(in: file, known: known)) { $0 + $1 } }
                let stock = Dictionary(uniqueKeysWithValues: known.map { ($0, 1) }).merging(["forwarded": 1]) { $1 }
                return StockDrift.findings(counts: found, stock: stock)
            }
        }

        /// The branches of `performSync` that read the outcome of the write
        /// and not the plan: the title is there, the read after the write
        /// answered, the queue took the stand, the status changed, the error
        /// was an offline one, the account was replaced meanwhile.
        static let outcomeBranches: Set<String> = [
            "guard let item else { return false }",
            "if raise {",
            "guard await queue.enqueue(",
            // Another device's place won while the write was on its way.
            "if lostMeanwhile {",
            "if let held = try? await provider.serverProgress(itemId: item.id) {",
            "guard !isOfAnotherAccount else { break }",
            "if syncStatus != .synced {",
            "if NetworkStatus.isOfflineError(error) {",
            "if syncStatus != .queued { showSourceHint(.queued) }",
            "if syncStatus != .failed { showSourceHint(.syncFailed) }",
        ]

        @Test("the round of the sync carries the plan out and decides nothing by the occasion or the source")
        func theRoundDecidesNothing() throws {
            let sync = try Tree.shared.file("Sources/ViewModels/PlayerViewModel+Sync.swift")
            let head = "private func performSync(_ origin: SyncOrigin, restoredAt: Double?) async -> Bool {"
            let own = [
                "if provider.capabilities.contains(.progressSync) {}",
                "if ItemNamespace.isPodcastEpisode(item.id) { return false }",
                "if origin == .stop { return false }",
                "guard abs(currentTime - lastSyncedTime) >= 5 else { return false }",
                "let sent = origin == .stop ? 0 : currentTime",
            ]
            try Fence.eachFile([sync], offenders: own.map { sync.replacing(head, with: "\(head)\n\($0)") }
                + [sync.replacing("SyncRules.plan(origin: origin", with: "SyncPlan(origin: origin"), sync.replacing(head, with: "gone")]) { file in
                guard let body = Self.body(of: head, in: file.code) else { return ["\(head) was not found"] }
                var out = body.contains("SyncRules.plan(origin: origin") ? [] : ["does not ask the plan"]
                out += body.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { line in
                    ["if ", "guard ", "switch ", "} else if ", "else if ", "while "].contains { line.hasPrefix($0) } || line.contains(" ? ")
                }.filter { !$0.contains("plan.") && !Self.outcomeBranches.contains($0) }.map { "decides itself: \($0)" }
                return out
            }
        }

        /// The default of the protocol answers for the sources of the tests;
        /// a source of the app that left it out would write over a place its
        /// server holds.
        @Test("every source of the app says itself whether its server keeps places")
        func everySourceNamesItsPlace() throws {
            let sources = try Tree.shared.files(in: ["Sources"]).filter {
                $0.code.contains(#/(?:class|extension) \w+: [^{]*\b(?:Audio|Music)Provider\b[^{]*\{/#)
            }
            #expect(sources.count == 10, "the sources of the app: \(sources.map(\.name))")
            Fence.eachFile(sources, offenders: [
                Self.planted("final class PlantedProvider: AudioProvider {\n    var providerId: String { \"planted\" }\n}"),
            ]) { file in
                file.squeezed.contains("func serverPlace(itemId: String) -> ServerPlace {") ? [] : ["leaves the answer to the default"]
            }
        }

        // MARK: - A wait is no stop

        /// The ways of a wait on the stream, and what would end playback on
        /// each of them.
        struct Wait: Sendable, CustomTestStringConvertible {
            let path: String
            let head: String
            let stops: [String]
            var testDescription: String { head }
        }

        static let waits: [Wait] = [
            Wait(path: "Sources/ViewModels/PlayerViewModel.swift", head: "private func observeStalls(of newPlayer: AVQueuePlayer) {",
                 stops: ["pause(", "stop(", ".rate = 0", "cannotPlay", "handleItemLoadFailure"]),
            Wait(path: "Sources/ViewModels/PlayerViewModel.swift", head: "private func watchTheWait(",
                 stops: ["pause(", "stop(", ".rate = 0", "cannotPlay", "handleItemLoadFailure"]),
            Wait(path: "Sources/ViewModels/PlayerViewModel.swift", head: "private func watchThePlace() {",
                 stops: ["pause(", "stop(", ".rate = 0", "cannotPlay", "handleItemLoadFailure"]),
            Wait(path: "Sources/ViewModels/PlaybackNotices.swift", head: "func streamWaits(_ waits: Bool, title: String?, itemId: String? = nil) {",
                 stops: ["pause(", "stop(", "halt", "cannotPlay", "loadFailed"]),
        ]

        @Test("a wait on the stream never stops playback, however long it lasts", arguments: waits)
        func aWaitStopsNothing(wait: Wait) throws {
            let file = try Tree.shared.file(wait.path)
            try Fence.eachFile([file], offenders: wait.stops.map { file.replacing(wait.head, with: "\(wait.head) x\($0)") }
                + [file.replacing(wait.head, with: "gone")]) { file in
                guard let body = Self.body(of: wait.head, in: file.squeezed) else { return ["\(wait.head) was not found"] }
                return wait.stops.filter { body.contains($0) }.map { "stops playback: \($0)" }
            }
        }

        // MARK: - The callers of one worker

        struct Caller: Sendable, CustomTestStringConvertible {
            let path: String
            let head: String
            /// What its body must ask, in this order, and what it must not
            /// decide itself.
            let asks: [String]
            let leaves: [String]
            var testDescription: String { "\(path): \(head)" }
        }

        private static let ownDecisions = ["lastPlayedItemIdValue", "playWithServerCheck", "open(item:"]
        private static let resume = "Sources/ViewModels/PlayerCoordinator+Resume.swift"
        private static let podcasts = "Sources/Providers/PodcastSubscriptions.swift"
        private static let player = "Sources/ViewModels/PlayerViewModel.swift"

        static let callers: [Caller] = [
            Caller(path: "Sources/Views/LibraryView.swift", head: "private func handlePendingResumeRequest() async",
                   asks: ["playerCoordinator.resume("], leaves: ownDecisions),
            Caller(path: "Sources/AppShortcuts.swift", head: "func perform() async throws -> some IntentResult", asks: [], leaves: ownDecisions),
            Caller(path: "Sources/Models/WidgetShared.swift", head: "func perform() async throws -> some IntentResult",
                   asks: ["Self.run("], leaves: ownDecisions + ["ResumeRequest"]),
            // A named or last title is that title, not its show's newest
            // episode, and resolves as the app's own restore resolves it.
            Caller(path: resume, head: "func resume(namedItemId: String?, by caller: ResumeCaller,",
                   asks: ["await self.resolveStandbyItem(id, entries: entries, allowsShowNewest: allowsShowNewest)", "resolve(namedItemId, entries, false)", "resolve(lastPlayedId, entries, false)", "lastResumeTarget = target"], leaves: []),
            // Each way a fresh feed meets a followed show hands its arrivals over.
            Caller(path: podcasts, head: "func absorb(_ fresh: PodcastShow, showId: String) async -> Int? {",
                   asks: ["PodcastIdentity.merge(", "UpNextArrivals.take("], leaves: []),
            Caller(path: podcasts, head: "func recheckAccess(showId: String) async {", asks: ["PodcastIdentity.merge(", "UpNextArrivals.take("], leaves: []),
            Caller(path: podcasts, head: "func follow(urlString:", asks: ["PodcastIdentity.merge(", "UpNextArrivals.take("], leaves: []),
            Caller(path: podcasts, head: "func refreshAll() async {",
                   asks: ["Self.mergedRefresh(current: shows, fetched: fetched)", "UpNextArrivals.take("], leaves: []),
            // Only a refresh that is adopted moves the known episodes, and its
            // arrivals go once the bridge to the feeds is new.
            Caller(path: "Sources/Providers/ABSPodcastProvider.swift", head: "if ABSPodcastRefreshRule.adopts(",
                   asks: ["known.adopt(loaded, complete: fetched.failures == 0)", "replaceShows(loaded,", "UpNextArrivals.take(found: found, queue: upNext)"], leaves: []),
            // The planner and the gate wait in the one line.
            Caller(path: "Sources/ViewModels/StreamPlanner.swift", head: "final class StreamPlanner {", asks: ["TurnLine"], leaves: ["private var turns:"]),
            Caller(path: "Sources/Networking/SizingGate.swift", head: "SizingGate", asks: ["TurnLine"], leaves: ["private var waiting:"]),
            // A plan holds the access it was asked with: every queue built
            // after a renewal drops the old ones first.
            // A tap on a chapter waits for a load that has to come first, and
            // not for the jump's own write to the server, which runs beside.
            Caller(path: "Sources/Views/BookDetailScreen.swift", head: "private func play(_ chapter: ABSChapter) async {",
                   asks: ["!vm.startsOverUnheard", "await vm.play(from: chapter.start"], leaves: ["await vm.seek("]),
            Caller(path: player, head: "func play(from place: Double, caller: String = #function) async {",
                   asks: ["await readyForAJump(to: place)", "Task { await seek(to: place) }", "personsRefusal == refusals", "await playWithServerCheck(caller: caller, after: jump"],
                   leaves: ["await Task { await seek(", "await jump.value"]),
            Caller(path: player, head: "func seek(to time: Double, userInitiated: Bool = true, settles: Bool = true, saysRefusal: Bool = false, by kind: SyncRules.PersonsJump = .chosen) async {",
                   asks: ["dropPlansOfChangedAccess()", "buildQueue(startingAtTrackIndex: targetIndex"], leaves: []),
            Caller(path: player, head: "private func queueAgain(from index: Int) {", asks: ["dropPlansOfChangedAccess()", "planWindow(from: index)"], leaves: []),
            Caller(path: player, head: "private func rebuildAfterLoadFailure(from index: Int, seekWithin: Double, reason: String,",
                   asks: ["dropPlansOfChangedAccess()", "Self.awaitPlan(url, of: planner"], leaves: []),
            // Playback that reaches a track moves the window of the plans, so
            // the track after it is asked in time.
            Caller(path: player, head: "private func tick() {", asks: ["self.currentTrackIndex = idx", "self.planWindow(from: idx)"], leaves: []),
        ]

        @Test("a caller asks the one worker and keeps no decision of its own", arguments: callers)
        func theCallerAsksTheWorker(caller: Caller) throws {
            let file = try Tree.shared.file(caller.path)
            let head = caller.head.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            let deaf = caller.asks.map { TreeFile(path: file.path, text: file.squeezed.replacingOccurrences(of: $0, with: "other(")) }
            let headless = TreeFile(path: file.path, text: file.squeezed.replacingOccurrences(of: head, with: "gone"))
            let deciding = caller.leaves.map { form in
                TreeFile(path: file.path, text: file.squeezed.replacingOccurrences(of: head, with: "\(head) /* */ \(form)"))
            }
            var swapped: [TreeFile] = []
            if let first = caller.asks.first, let last = caller.asks.last, first != last {
                swapped = [TreeFile(path: file.path, text: file.squeezed.replacingOccurrences(of: first, with: "/*first*/")
                    .replacingOccurrences(of: last, with: first).replacingOccurrences(of: "/*first*/", with: last))]
            }
            try Fence.eachFile([file], offenders: [headless] + deaf + deciding + swapped) { file in
                guard let body = Self.body(of: head, in: file.squeezed) else { return ["\(head) was not found"] }
                var out = caller.leaves.filter { body.contains($0) }.map { "decides itself: \($0)" }
                var from = body.startIndex
                for ask in caller.asks {
                    guard let hit = body.range(of: ask, range: from..<body.endIndex) else {
                        out.append("does not ask in its turn: \(ask)")
                        break
                    }
                    from = hit.upperBound
                }
                return out
            }
        }
    }
}
