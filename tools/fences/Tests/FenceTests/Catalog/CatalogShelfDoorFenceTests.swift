// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// Every surface with catalogue shelves asks `CatalogShelfSource`: for
    /// the shelves themselves (through the day store), for the placeholder
    /// of a cold visit, and for whether a pass counts as finished.
    @Suite struct CatalogShelfDoorFenceTests {
        static let door = "Sources/Networking/FreeCatalogClients.swift"
        static let page = "Sources/Views/CatalogSourcePage.swift"
        static let music = "Sources/Views/Music/ArchiveMusicPages.swift"

        /// The questions behind the door, which answer past the day store.
        static let behind = ["CatalogShelfSource.decadePage(", "ArchiveOrgClient.popularMusic("]

        @Test("no surface asks a shelf past the day store")
        func theShelvesGoThroughTheOneDoor() throws {
            // The seam of the loaders calls the client by its live value;
            // the loaders keep a day of their own.
            let homes: Set<String> = [Self.door, "Sources/ViewModels/CatalogClients.swift"]
            let page = try Tree.shared.file(Self.page), music = try Tree.shared.file(Self.music)
            Fence.eachFile(try Tree.shared.sources().filter { !homes.contains($0.path) }, offenders: [
                page.replacing("CatalogShelfSource.decadePreview(", with: "CatalogShelfSource.decadePage("),
                music.replacing("CatalogShelfSource.areaPopular(", with: "ArchiveOrgClient.popularMusic("),
            ]) { file in
                Self.behind.filter(file.squeezed.contains).map { "asks \($0) itself" }
            }
        }

        /// The placeholder of a cold visit: the surface, its kept stock, its
        /// outstanding pass and its day, each its own.
        static let placeholder = OneDecision(
            "CatalogShelfSource.showsShelfPlaceholder(",
            in: "Sources/Networking/FreeCatalogClients.swift",
            askedIn: [
                "Sources/Views/CatalogSourcePage.swift": ["CatalogShelfSource.showsShelfPlaceholder(surface: source.rawValue, kept: KeptRead.placeholder(stockService.read(source.rawValue)), passOutstanding: hasChips && !shelvesLoaded && source.isAllowed, dayIsEmpty: knownShelfKeys.isEmpty)"],
                "Sources/Views/Music/ArchiveMusicPages.swift": [
                    "CatalogShelfSource.showsShelfPlaceholder(surface: area.key, kept: KeptRead.placeholder(stockService.read(area.key)), passOutstanding: area.hasGenreShelves && !shelvesLoaded && sourceIsOn, dayIsEmpty: CatalogShelfSource.storedDay(surface: area.key).isEmpty)",
                    "CatalogShelfSource.showsShelfPlaceholder(surface: key, kept: KeptRead.placeholder(stockService.read(key)), passOutstanding: rows.isEmpty && !loadFailed, dayIsEmpty: CatalogShelfSource.storedDay(surface: key).isEmpty)",
                ],
            ],
            beside: [(#"showsLoadingPlaceholder\("#, "CatalogShelfSource.showsLoadingPlaceholder(source)")])

        /// Whether a pass counts as finished, from what it really brought.
        static let booking = OneDecision(
            "CatalogShelfSource.passCounts(",
            in: "Sources/Networking/FreeCatalogClients.swift",
            askedIn: ["Sources/Views/CatalogSourcePage.swift": ["CatalogShelfSource.passCounts(cancelled: Task.isCancelled, filled: shelfStock.count, failed: failures.count)"]])

        @Test("every surface asks the one rule whether its placeholder stands, with its own stock, pass and day")
        func everyPlaceholderAsksTheOneRule() throws {
            try Fence.decision(Self.placeholder, in: Tree.shared.sources())
        }

        @Test("a pass over shelves is judged by the one rule, with what it brought")
        func thePassIsJudgedByTheOneRule() throws {
            try Fence.decision(Self.booking, in: Tree.shared.sources())
        }

        /// STOCK WITHOUT SINGLE REASONS: each surface with shelves, the source
        /// page, the music area and the shellac page, makes one placeholder and
        /// draws it wherever its shelves would stand.
        static let placeholders = [
            "made CatalogSourcePage.swift": 1, "drawn CatalogSourcePage.swift": 1,
            "made ArchiveMusicPages.swift": 2, "drawn ArchiveMusicPages.swift": 3,
        ]

        @Test("each surface with shelves makes its placeholder and draws it")
        func everySurfaceDrawsItsPlaceholder() throws {
            let page = try Tree.shared.file(Self.page), music = try Tree.shared.file(Self.music)
            try Fence.stock(try Tree.shared.sources(), keyed: Self.placeholders, offenders: [
                page.replacing("if showsShelfPlaceholder {", with: "if false {"),
                music.replacing("} else if showsShelfPlaceholder {", with: "} else {"),
                music.replacing("private var showsShelfPlaceholder: Bool {\n        let key", with: "private var gone: Bool {\n        let key"),
                TreeFile.planted("private var showsShelfPlaceholder: Bool {\n true\n}"),
            ]) { file in
                ["made \(file.name)": file.squeezed.components(separatedBy: "var showsShelfPlaceholder: Bool {").count - 1,
                 "drawn \(file.name)": file.squeezed.components(separatedBy: "if showsShelfPlaceholder {").count - 1]
                    .filter { $0.value > 0 }
            }
        }

        /// A pass that books itself before its work is gone for the life of
        /// the page once it is cancelled, and a failure that is swallowed
        /// looks like an empty source.
        @Test("a pass over shelves books itself after its work, never when cancelled, and names its failures")
        func aPassBooksItselfAfterItsWork() throws {
            let page = try Tree.shared.file(Self.page), music = try Tree.shared.file(Self.music)
            let files = try Tree.shared.sources()
            #expect(files.contains { $0.code.contains("shelvesLoaded = true") }, "no surface books a pass by this name")
            Fence.eachFile(files, offenders: [
                page.replacing("shelvesLoading = true\n", with: "shelvesLoading = true\n        shelvesLoaded = true\n"),
                page.replacing("if counts { shelvesLoaded = true }", with: "shelvesLoaded = true"),
                page.replacing("cancelled: Task.isCancelled,", with: "cancelled: false,"),
                music.replacing("if !Task.isCancelled { shelvesLoaded = true }", with: "shelvesLoaded = true"),
                page.replacing("shelfFailures = failures\n", with: "\n"),
                music.replacing("shelfFailures = failures\n", with: "\n"),
                music.replacing("let answer = try await CatalogShelfSource.musicPage(", with: "let answer = try? await CatalogShelfSource.musicPage("),
            ]) { file in
                let text = file.squeezed
                var found: [String] = []
                for booking in text.ranges(of: "shelvesLoaded = true") {
                    let before = text[..<booking.lowerBound]
                    guard let start = before.range(of: "func ", options: .backwards) else {
                        found.append("a pass booked outside a function")
                        continue
                    }
                    let pass = text[start.lowerBound..<booking.lowerBound]
                    if !pass.contains("withTaskGroup(") { found.append("a pass booked before its work") }
                    let byRule = pass.contains("let counts = CatalogShelfSource.passCounts(cancelled: Task.isCancelled,")
                        && pass.hasSuffix("if counts { ")
                    if !byRule, !pass.hasSuffix("if !Task.isCancelled { ") { found.append("a cancelled pass booked as finished") }
                    if pass.contains("try? await") || !pass.contains("CatalogPageFailure.sentence(for:") { found.append("a failure of a shelf goes unsaid") }
                    if !pass.contains("shelfFailures = failures ") { found.append("the page does not learn which shelves failed") }
                }
                return found
            }
        }

        /// A series page shows its head before its parts are read.
        @Test("a series page takes its quick head from the rule that names it")
        func theQuickHeadIsNamed() throws {
            let page = try Tree.shared.file(Self.page)
            Fence.eachFile([page], offenders: [
                page.replacing("quick = Self.quickHead(meta, itemId: itemId)", with: "quick = nil"),
                page.replacing("Self.quickHead(meta, itemId: itemId)", with: "Self.quickHead(meta, itemId: \"\")"),
            ]) { file in
                file.squeezed.contains("quick = Self.quickHead(meta, itemId: itemId)") ? [] : ["the quick head goes past the rule"]
            }
        }

        /// Multi-author collections stay findable behind the single works.
        @Test("every shelf of books asks for the collections last")
        func theCollectionsComeLast() throws {
            let page = try Tree.shared.file(Self.page)
            let files = try Tree.shared.sources()
            #expect(files.contains { $0.squeezed.contains("CatalogShelfEntries.shelf(") }, "nobody builds a shelf by this name")
            Fence.eachFile(files, offenders: [
                page.replacing("collectionsLast: true", with: "collectionsLast: false"),
                page.replacing(", collectionsLast: true", with: ""),
            ]) { file in
                file.squeezed.matches(of: #/CatalogShelfEntries\.shelf\(([^)]*)\)/#)
                    .filter { !$0.output.1.contains("collectionsLast: true") }
                    .map { "a shelf without the order: \($0.output.1)" }
            }
        }
    }
}
