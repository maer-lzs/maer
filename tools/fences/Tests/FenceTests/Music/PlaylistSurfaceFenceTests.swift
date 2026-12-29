// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// Decisions about playlists and folders that the views ask of one
    /// function each: a view that decides by itself, or puts a fixed value
    /// in the place of the answer, is a finding.
    @Suite struct PlaylistDecisionFenceTests {
        static let decisions: [OneDecision] = [
            OneDecision("PlaylistNaming.name(", in: "Sources/Models/PlaylistNaming.swift",
                        askedIn: [
                            // The button is closed by the same answer that names the list.
                            "Sources/Views/Music/PlaylistCard.swift": ["PlaylistNaming.name(typed: renameText)", "PlaylistNaming.name(typed: renameText)"],
                            "Sources/Views/Music/MusicAlbumView.swift": ["PlaylistNaming.name(typed: renameText)", "PlaylistNaming.name(typed: renameText)"],
                            "Sources/Views/Music/MusicLibraryPages.swift": ["PlaylistNaming.name(typed: newName)"],
                            "Sources/Providers/MaerPlaylists.swift": ["PlaylistNaming.name(typed: name)"],
                        ],
                        beside: [(#"renameText\.(?:isEmpty|trimming)"#, ".disabled(renameText.isEmpty)")]),
            OneDecision("PlaylistNaming.shown(", in: "Sources/Models/PlaylistNaming.swift",
                        askedIn: ["Sources/Views/Music/MusicAlbumView.swift": ["PlaylistNaming.shown(renamed: renamedTitle, opened: item.title)",
                                                                              "PlaylistNaming.shown(renamed: renamedTitle, opened: item.title)"]],
                        beside: [(#"renamedTitle \?\?"#, "DetailHeader(title: renamedTitle ?? item.title)"),
                                 (#"renameText = item\.title"#, "renameText = item.title")]),
            OneDecision("PlaylistPresentation.offersShuffle(", in: "Sources/Models/PlaylistPresentation.swift",
                        askedIn: ["Sources/Views/Music/PlaylistCard.swift": ["PlaylistPresentation.offersShuffle(trackCount: source.songCount)"],
                                  "Sources/Views/Music/OwnListTile.swift": ["PlaylistPresentation.offersShuffle(trackCount: source.songCount)"]],
                        beside: [(#"isPlayable: \w+\.songCount"#, "isPlayable: source.songCount > 0"), (#"isPlayable: (?:true|false)\b"#, "isPlayable: true,")]),
            // One mosaic: the app's one view and the pictures of the car.
            OneDecision("PlaylistPresentation.mosaicRows(", in: "Sources/Models/PlaylistPresentation.swift",
                        askedIn: ["Sources/Views/Music/PlaylistArtwork.swift": ["PlaylistPresentation.mosaicRows(coverURLs.count)"],
                                  "Sources/CarPlay/CarPlaySceneDelegate.swift": ["PlaylistPresentation.mosaicRows(covers.count)"]],
                        beside: [(#"covers\.count == \d"#, "guard covers.count == 4 else { return first }")]),
            OneDecision("PlaylistHome.title(", in: "Sources/Views/Music/MusicNavigation.swift",
                        askedIn: ["Sources/Views/Music/PlaylistNameList.swift": ["PlaylistHome.title(of: lists)"]],
                        beside: [(#"LocalizedStringKey = \w+\.allSatisfy"#, #"let title: LocalizedStringKey = lists.allSatisfy(\.isRoutine)"#)]),
            OneDecision("PodcastFolder.edit(", in: "Sources/Models/PodcastFolder.swift",
                        askedIn: ["Sources/Providers/MaerPlaylists.swift": ["PodcastFolder.edit(folder.itemIds, candidates: candidates, chosen: chosen)"],
                                  "Sources/Views/Podcasts/AddShowToFolderSheet.swift": ["PodcastFolder.edit(folder.itemIds, candidates: candidates, chosen: chosen)"]]),
            OneDecision("store.editFolder(", in: "Sources/Providers/MaerPlaylists.swift",
                        askedIn: ["Sources/Views/Podcasts/AddShowToFolderSheet.swift": ["store.editFolder(folder, name: newName, candidates: candidates, chosen: chosen)"]]),
            OneDecision("PodcastFolder.ruleIds(", in: "Sources/Models/PodcastFolder.swift",
                        askedIn: ["Sources/Providers/RoutinePlayback.swift": ["PodcastFolder.ruleIds(itemIds)"]]),
            // The covers of a device list: its card, its page, its tile, its
            // row, the folder's tile and page, and the ground of the pages. A page
            // draws them all.
            OneDecision("PlaylistCardSource.deviceCovers(", in: "Sources/Views/Music/PlaylistCard.swift",
                        askedIn: [
                            "Sources/Views/Music/MusicLibraryPages.swift": ["PlaylistCardSource.deviceCovers(playlist, router: router, limit: .max)"],
                            "Sources/Views/Music/PlaylistNameList.swift": ["PlaylistCardSource.deviceCovers(list, router: router)"],
                            "Sources/Views/CoverGround.swift": ["PlaylistCardSource.deviceCovers(list, router: router)"],
                            "Sources/Views/Music/OwnListTile.swift": ["PlaylistCardSource.deviceCovers(list, router: router)"],
                            "Sources/Views/Podcasts/PodcastFolderViews.swift": ["PlaylistCardSource.deviceCovers(folder, router: router)",
                                                                                "PlaylistCardSource.deviceCovers(folder, router: router, limit: .max)"],
                        ]),
        ]

        @Test("a decision about playlists and folders falls in its one function", arguments: decisions.indices)
        func theDecisions(_ index: Int) throws {
            try Fence.decision(Self.decisions[index], in: Tree.shared.sources())
        }
    }

    /// What stands where among the surfaces of playlists and folders, held
    /// over all views.
    @Suite struct PlaylistSurfaceFenceTests {
        /// The text of every block that begins with `head`, up to its brace.
        static func blocks(_ head: String, in code: String) -> [Substring] {
            code.ranges(of: head).map { start in
                var depth = 0
                var end = start.upperBound
                while end < code.endIndex {
                    if code[end] == "{" { depth += 1 }
                    if code[end] == "}" { depth -= 1; if depth <= 0 { break } }
                    end = code.index(after: end)
                }
                return code[start.upperBound..<end]
            }
        }

        @Test("the button that makes something in a sheet is the confirming button of its bar, never a line of the form")
        func createIsTheConfirmingButton() throws {
            let form = "Form { TextField(\"Name\", text: $name) Button(\"Create\") { create() } }"
            try Fence.eachFile(Tree.shared.files(in: ["Sources/Views"]), offenders: [TreeFile(path: "Sources/Views/X.swift", text: form)]) { file in
                let site = "Button(\"Create\")"
                let all = file.squeezed.ranges(of: site).count
                guard all > 0 else { return [] }
                let confirming = Self.blocks("ToolbarItem(placement: .confirmationAction)", in: file.squeezed)
                    .reduce(0) { $0 + $1.ranges(of: site).count }
                return all == confirming ? [] : ["\(all - confirming) Create buttons stand outside the confirming place"]
            }
        }

        @Test("a list is renamed in an alert only among the playlists; a folder is renamed in the sheet it was made in")
        func theFolderHasOneWayToRename() throws {
            let second = TreeFile(path: "Sources/Views/Podcasts/PodcastFolderViews.swift", text: ".alert(\"Rename\", isPresented: $renaming) {}")
            try Fence.eachFile(Tree.shared.files(in: ["Sources/Views"]), offenders: [second]) { file in
                file.squeezed.contains(".alert(\"Rename") && !file.path.hasPrefix("Sources/Views/Music/") ? ["a rename alert"] : []
            }
        }

        /// How often each form stands in each view, by path.
        // STOCK WITHOUT SINGLE REASONS: each form stands once per surface that
        // draws it; the comments name the promise.
        static let places: [String: [String: Int]] = [
            // The sheet that makes a folder edits it, too.
            "AddShowToFolderSheet(show: nil, editing: folder)": ["Sources/Views/Podcasts/PodcastFolderViews.swift": 1],
            // One way to a new list stands on the music page.
            "NewPlaylistCard {": ["Sources/Views/Music/MusicView.swift": 1],
            // The lists of each home but music stand on its tab, and all of
            // them on the page behind.
            "PlaylistHomeSection(home: .start,": ["Sources/Views/HomeView.swift": 1],
            "PlaylistHomeSection(home: .podcasts,": ["Sources/Views/PodcastsView.swift": 1],
            "PlaylistHomeSection(home: .library,": ["Sources/Views/LibraryView.swift": 1],
            "PlaylistHomeSection(home: home,": ["Sources/Views/Music/PlaylistNameList.swift": 1],
            // A folder stands in its own row, never among the names of the lists.
            "PodcastFolder.nameLists(SharedRows.playlists(at: home),": ["Sources/Views/Music/PlaylistNameList.swift": 1],
            // Both grids of shows leave out the folded ones.
            "RecentShowInfo.loose(": ["Sources/Views/PodcastsView.swift": 3],
            // Covers a source learned draw the page of a list again.
            "router.learnCovers(ids) { coverRound += 1 }": ["Sources/Views/Music/MusicLibraryPages.swift": 1],
            // The button that renames a list on its page is closed without a name.
            "store.rename(playlistId: playlistId, to: newName) } .disabled(PlaylistNaming.name(typed: newName) == nil)": ["Sources/Views/Music/MusicLibraryPages.swift": 1],
            "let round = coverRound": ["Sources/Views/Music/MusicLibraryPages.swift": 1],
            // The music page, the page of its playlists and the section observe
            // the lists; of Start only the small view that says nothing is here yet.
            "@ObservedObject private var maerPlaylists = MaerPlaylists.shared": ["Sources/Views/HomeView.swift": 1, "Sources/Views/Music/MusicView.swift": 1, "Sources/Views/Music/MusicBrowseViews.swift": 1, "Sources/Views/Music/PlaylistNameList.swift": 1],
            // A heard list or a hidden title draws the rows again.
            "publisher(for: .continueHiddenChanged)) { _ in hiddenRevision += 1 }": ["Sources/Views/HomeView.swift": 1, "Sources/Views/PodcastsView.swift": 2],
        ]

        @Test("each surface of the lists and folders stands where it belongs, as often as it belongs there", arguments: places.keys.sorted())
        func thePlaces(_ form: String) throws { try Fence.places(of: form, are: Self.places[form] ?? [:]) }

        @Test("every view is drawn by something that ships")
        func everyViewIsDrawn() throws {
            let idle = TreeFile(path: "Sources/Views/Idle.swift", text: "struct IdleView: View { var body: some View { EmptyView() } }")
            // With the simple boundary a name behind its receiver counts too.
            let views = /\bstruct (\w+)(?:<[^>]*>)?\s*:[^{]*\bView\b[^{]*\{/.wordBoundaryKind(.simple)
            let calls = /(?:(struct|extension)\s+)?\b([A-Z]\w*)(?:<[^>]*>)?\s*[({.]/.wordBoundaryKind(.simple)
            try Fence.wholeSet(Tree.shared.shipped(), offenders: [idle]) { files in
                let declared = files.flatMap { file in
                    file.code.matches(of: views).map { (file.path, String($0.1)) }
                }
                let uses = files.reduce(into: Set<String>()) { uses, file in
                    for use in file.code.matches(of: calls) where use.1 == nil {
                        uses.insert(String(use.2))
                    }
                }
                return declared.filter { !uses.contains($0.1) }.map { "\($0.0): nothing draws \($0.1)" }
            }
        }
    }
}

extension Fence {
    /// Holds how often a passage of code stands in each file that ships, in
    /// both directions; the passage is written with single spaces.
    static func places(of form: String, are expected: [String: Int], sourceLocation: SourceLocation = #_sourceLocation) throws {
        #expect(!expected.isEmpty, "a form that stands nowhere", sourceLocation: sourceLocation)
        let sources = try Tree.shared.shipped()
        let gone = try expected.keys.sorted().map { try sources.at($0).replacingSqueezed(form, with: "") }
        let twice = TreeFile(path: "Sources/Views/Planted.swift", text: form + "next")
        try wholeSet(sources, offenders: gone + [twice], sourceLocation: sourceLocation) { files in
            var counts: [String: Int] = [:]
            for file in files {
                let count = file.squeezed.ranges(of: form).count
                if count > 0 { counts[file.path] = count }
            }
            return StockDrift.findings(counts: counts, stock: expected)
        }
    }
}

extension TreeFile {
    /// This file with its code squeezed and a passage of that form replaced.
    func replacingSqueezed(_ old: String, with new: String) -> TreeFile {
        TreeFile(path: path, text: squeezed.replacingOccurrences(of: old, with: new))
    }
}
