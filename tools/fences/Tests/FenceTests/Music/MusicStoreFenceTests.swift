// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// What the app keeps of music servers, who may touch it, and what a
    /// page says before a server answered.
    @Suite struct MusicStoreFenceTests {
        static let namesTheOwners = ["Sources/ViewModels/LibraryViewModel.swift", "Sources/Networking/SyncQueue.swift",
                                     "Sources/Networking/OutwardServerTag.swift", "Sources/Models/ItemOwners.swift",
                                     "Sources/Storage/ItemOwnerShelf.swift", "Sources/Storage/HeldStands.swift"]

        @Test("the register of the owners does not travel: only the load, the queue, the held stands and the outward tag name it")
        func theOwnerRegisterNeverTravels() throws {
            let carrier = TreeFile(path: "Sources/Networking/XCloudSync.swift", text: "cloud.set(ItemOwnerShelf.load())")
            let gone = TreeFile(path: "Sources/Networking/SyncQueue.swift", text: "final class SyncQueue {}")
            try Fence.wholeSet(Tree.shared.sources(), offenders: [carrier, gone]) { files in
                Set(files.filter { $0.code.contains("ItemOwner") || $0.code.contains("item-owners") }.map(\.path))
                    .symmetricDifference(Self.namesTheOwners).sorted().map { "\($0): names the register, or no longer does" }
            }
        }

        @Test("the salt of the outward ids is named by its own type alone, and an outward id is built by the shortcuts alone")
        func onlyTheTagKnowsTheSalt() throws {
            let salt = TreeFile(path: "Sources/X.swift", text: "KeychainStore.read(forKey: \"outwardSalt\")")
            let id = TreeFile(path: "Sources/X.swift", text: "let ref = OutwardItemRef.ref(itemId: id, serverTag: tag)")
            let places = ["\"outwardSalt\"": "Sources/Networking/OutwardServerTag.swift", "OutwardServerTag.salt(": "",
                          "OutwardServerTag.saltAccount": "", "OutwardItemRef.ref(": "Sources/AppShortcuts.swift",
                          "OutwardItemRef.itemId(": "Sources/AppShortcuts.swift"]
            try Fence.eachFile(Tree.shared.sources(), offenders: [salt, id]) { file in
                places.filter { file.squeezed.contains($0.key) && file.path != $0.value }.map { "names \($0.key)" }
            }
        }

        /// Two first callers would make two salts, and the ids handed out
        /// under the first would no longer resolve.
        @Test("a salt is made only under the lock")
        func theSaltIsMadeUnderTheLock() throws {
            let offender = TreeFile(path: "Sources/Networking/OutwardServerTag.swift",
                                    text: "static func appSalt() -> Data? {\n    salt(read: { read() }, write: { write($0) }, random: { made() })\n}")
            try Fence.eachFile(Tree.shared.sources(), offenders: [offender]) { file in
                file.codeLines.filter {
                    $0.contains("salt(read:") && $0.range(of: #"(?<!func )\bsalt\(read:"#, options: .regularExpression) != nil && !$0.contains("saltMaking.withLock")
                }.map { "a salt made beside the lock: \($0)" }
            }
        }

        @Test("the removal marks of two snapshots are compared by the merge rule alone")
        func onlyTheRuleComparesRemovalMarks() throws {
            let offender = TreeFile(path: "Sources/Networking/X.swift", text: "if a || outcome.tombstones != local.tombstones { store() }")
            let files = try Tree.shared.sources().filter { $0.path != "Sources/Models/MaerPlaylistMerge.swift" }
            Fence.eachFile(files, offenders: [offender]) { file in
                file.code.range(of: #"tombstones\s*[!=]=|[!=]=\s*\w+\.tombstones"#, options: .regularExpression) == nil
                    ? [] : ["compares removal marks by hand"]
            }
        }

        static let lateValues = "Sources/Providers/LateMusicValues.swift"

        @Test("no failed music source stands as an empty row of the start page, and every late answer carries its pass")
        func everyAnswerCarriesItsPass() throws {
            let empty = TreeFile(path: "Sources/Views/X.swift", text: "let late = (try? await musicProvider.fetchAllProgress()) ?? [:]")
            let unnamed = TreeFile(path: "Sources/Views/X.swift", text: "LateMusicValues.shared.setProgress(late)")
            let files = try Tree.shared.sources().filter { $0.path != Self.lateValues }
            Fence.eachFile(files, offenders: [empty, unnamed]) { file in
                (file.code.range(of: #"try\?\s*await\s+musicProvider\."#, options: .regularExpression) == nil
                    ? [] : ["a failed music source stands for nothing found"])
                    + file.codeLines.filter { line in
                        [".setProgress(", ".setNewAlbums(", ".setShelf(", ".setStartedAlbums("].contains { line.contains($0) } && !line.contains("pass:")
                    }.map { "an answer without its pass: \($0)" }
            }
        }

        // MARK: The shell of the music pages

        /// The views of a file that ask the device's music server, each with
        /// its code up to the next type.
        static func musicViews(in file: TreeFile) -> [(name: String, body: String)] {
            guard file.code.contains("musicProvider") else { return [] }
            var views: [(name: String, body: String)] = []
            var open: (name: String, body: String)?
            func close() {
                if let view = open, view.body.range(of: #"(?<![A-Za-z0-9_])musicProvider(?![A-Za-z0-9_(])"#, options: .regularExpression) != nil {
                    views.append(view)
                }
                open = nil
            }
            for line in file.codeLines {
                let starts = line.range(of: #"^(?:private |fileprivate |final |@MainActor )*(?:struct|class|enum|extension|actor) "#,
                                        options: .regularExpression)
                if let starts {
                    close()
                    if line.range(of: #"^(?:private |fileprivate )?struct \w+(?:<[^>]*>)?\s*:\s*View\b"#, options: .regularExpression) != nil {
                        open = (String(line[starts.upperBound...].prefix { $0.isLetter || $0.isNumber || $0 == "_" }), "")
                    }
                }
                open?.body += String(line) + "\n"
            }
            close()
            return views
        }

        /// The view that may ask without the shell.
        static let withoutTheShell = ["HomeView": "its music rows hide themselves when empty and never say none"]
        static let shelled: Set<String> = ["MusicView", "MusicAlbumsPage", "MusicSongsPage", "MusicGenresPage", "MusicGenreDetailPage", "MusicShelfPage"]

        /// What a view with the shell must say: that it listens, and whether
        /// it has asked, from its runs and never as a fixed value.
        static func missing(in view: (name: String, body: String)) -> [String] {
            let flat = view.body.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            var out: [String] = []
            if !flat.contains("MusicPageBody(") { out.append("draws no shell") }
            if !flat.contains(".onMusicSourcesChange") && !flat.contains(".reasksOnSourcesChange(") { out.append("does not listen to the sources") }
            if !flat.contains("asked: vm.hasAsked,") && !flat.contains("asked: runs.hasStarted,") { out.append("does not say from its runs whether it asked") }
            if flat.contains("asked: true") || flat.contains("asked: false") { out.append("says whether it asked with a fixed value") }
            if flat.contains(".reasksOnSourcesChange("), !flat.contains("asked: { runs.hasStarted }") { out.append("listens without saying whether it asked") }
            return out
        }

        @Test("no music surface says none before a server was asked: each draws the one shell and listens to the sources")
        func everyMusicSurfaceAsksBeforeItSaysNone() throws {
            let bare = TreeFile(path: "Sources/Views/X.swift", text: """
            struct Bare: View {
                var body: some View { Text("x") }
                func load() async { _ = try? await AppSession.shared.musicProvider.genres() }
            }
            """)
            let fixed = TreeFile(path: "Sources/Views/X.swift", text: """
            struct Fixed: View {
                private var music: MusicProvider { AppSession.shared.musicProvider }
                var body: some View {
                    MusicPageBody(state: MusicPageState.of(asked: true), retry: {}) { EmptyView() }
                        .reasksOnSourcesChange(serverMissing: $m, reachable: { true }, reload: {})
                }
            }
            """)
            let gone = TreeFile(path: "Sources/Views/HomeView.swift", text: "struct HomeView: View {}")
            try Fence.wholeSet(Tree.shared.sources(), offenders: [bare, fixed, gone]) { files in
                let views = files.flatMap(Self.musicViews)
                let names = Set(views.map(\.name))
                return views.filter { Self.withoutTheShell[$0.name] == nil }
                    .flatMap { view in Self.missing(in: view).map { "\(view.name) \($0)" } }
                    + names.symmetricDifference(Self.shelled.union(Self.withoutTheShell.keys)).sorted()
                        .map { "\($0): came to the music surfaces, or left them" }
            }
        }

        @Test("every load of a music page hands in the provider's own reachability and names the run it belongs to")
        func everyPageLoadNamesItsRun() throws {
            let fixed = TreeFile(path: "Sources/Views/X.swift", text: "await MusicPageLoad.run(\"x\", reachable: true, isCurrent: { runs.isCurrent(run) }) { [1] }")
            let unnamed = TreeFile(path: "Sources/Views/X.swift", text: "await MusicPageLoad.run(\"x\", reachable: provider.isAvailable, isCurrent: { true }) { [1] }")
            try Fence.wholeSet(Tree.shared.sources(), offenders: [fixed, unnamed]) { files in
                let calls = files.flatMap { $0.squeezed.components(separatedBy: "MusicPageLoad.run(").dropFirst() }
                return (calls.isEmpty ? ["no page loads through the one shell any more"] : []) + calls.flatMap { call -> [String] in
                    let head = call.prefix { $0 != "{" }
                    let run = call.dropFirst(head.count).dropFirst().prefix { $0 != "}" }
                    return (["reachable: provider.isAvailable,", "reachable: source.reachable(),"].contains { head.contains($0) } ? [] : ["a load that does not ask the provider: \(head)"])
                        + (head.hasSuffix("isCurrent: ") && run.contains("uns.isCurrent(run)") ? [] : ["a load without its run: \(head)"])
                }
            }
        }

        // MARK: The stamps and the move of the ids

        /// Every device row of a title is stamped with its server where it is
        /// written and asked for it where it is read.
        static let stamps: [String: [String]] = [
            "Sources/Models/ListeningStore.swift": ["MusicServerStampBook.stamp(", "MusicServerStampBook.isElsewhere("],
            "Sources/Networking/DownloadManager.swift": ["MusicServerStampBook.stamp(", "MusicServerStampBook.isElsewhere("],
            "Sources/Networking/ImageCache.swift": ["MusicServerStampBook.isElsewhere("],
            "Sources/Providers/PlayQueue.swift": ["MusicServerStampBook.stamp(", "MusicServerStampBook.shown("],
            "Sources/Providers/PlaybackContext.swift": ["MusicServerStampBook.stamp(", "MusicServerStampBook.shown("],
            "Sources/Storage/ListenHistory.swift": ["MusicServerStampBook.stamp(", "MusicServerStampBook.isElsewhere("],
            "Sources/Networking/NavidromeRekeyRun.swift": ["MusicServerStampBook.rekey("],
            "Sources/Views/Music/MusicLibraryPages.swift": ["PlaylistShown.entries("],
            "Sources/Views/Music/PlaylistCard.swift": ["PlaylistShown.entries("],
        ]

        @Test("every device row of a title is stamped where it is written and asked where it is read")
        func everyRowIsStampedAndAsked() throws {
            let silent = Self.stamps.keys.sorted().map { TreeFile(path: $0, text: "enum Silent {}") }
            try Fence.wholeSet(Tree.shared.files(Self.stamps.keys.sorted()), offenders: silent) { files in
                files.flatMap { file in
                    (Self.stamps[file.path] ?? []).filter { !file.code.contains($0) }.map { "\(file.path) no longer calls \($0)" }
                }
            }
        }

        /// The steps whose stores have no rows a start could miss.
        static let withoutRows = ["choices", "stamps", "songlist"]

        @Test("every step of the move to new ids says which rows its store missed at the start")
        func everyStepNamesItsMissedRows() throws {
            let offender = TreeFile(path: "Sources/Networking/X.swift", text: "Step(name: \"queue\") { map in PlayQueue.shared.rekey(map) }")
            try Fence.wholeSet(Tree.shared.sources(), offenders: [offender]) { files in
                let calls = files.flatMap { $0.squeezed.components(separatedBy: "Step(name: \"").dropFirst() }
                return (calls.isEmpty ? ["the move has no steps, or they have another name"] : []) + calls.compactMap { call -> String? in
                    let name = String(call.prefix { $0 != "\"" })
                    let rest = call.dropFirst(name.count + 1)
                    return rest.hasPrefix(", missedRows: {") || Self.withoutRows.contains(name) ? nil : "the step \(name) does not name its missed rows"
                }
            }
        }

        /// The syncs that hold a round while the music server's id form is
        /// open ask, unless told, the server of the app's own settings: a
        /// test built without saying it depends on what an earlier one left.
        @Test("every sync a test builds says whether the form of the ids is settled")
        func everyTestConstructionNamesTheForm() throws {
            let types = ["UserChoice", "MaerPlaylist"].map { $0 + "CloudSync(" }
            let choices = TreeFile(path: "MaerTests/X.swift", text: "let s = \(types[0])defaults: d,\n  now: { f(1) })")
            let lists = TreeFile(path: "MaerTests/X.swift", text: "let r = \(types[1])carrier: c(), playlists: p)")
            try Fence.wholeSet(Tree.shared.files(in: ["MaerTests"]), offenders: [choices, lists]) { files in
                types.flatMap { type -> [String] in
                    let calls = files.flatMap { file in file.code.components(separatedBy: type).dropFirst().map { (file.path, $0) } }
                    return (calls.isEmpty ? ["no test builds \(type)"] : []) + calls.filter { _, rest in
                        var depth = 1
                        let arguments = rest.prefix { sign in
                            if sign == "(" { depth += 1 } else if sign == ")" { depth -= 1 }
                            return depth > 0
                        }
                        return !arguments.contains("idFormSettled:")
                    }.map { "\($0.0): \(type) leaves the id form to the app's settings" }
                }
            }
        }
    }
}
