// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// What the radio's views and its provider do in an order or at a place
    /// no test can run them at.
    @Suite struct RadioSurfaceFenceTests {
        static let tab = "Sources/Views/Radio/RadioView.swift"
        static let provider = "Sources/Providers/RadioProvider.swift"

        /// The body of a function, comments left out; nil when it is gone.
        static func body(of signature: String, in file: TreeFile) -> String? {
            let code = file.squeezed
            guard let start = code.range(of: signature),
                  let open = code.range(of: " {", range: start.upperBound..<code.endIndex) else { return nil }
            let rest = Array(code[open.lowerBound...].dropFirst().utf8)
            return SwiftBrackets.closing(rest, from: 0).map { String(decoding: rest[...$0], as: UTF8.self) }
        }

        // MARK: Lists of stations

        /// Readers that ask again by another way.
        static let otherWays: [String: String] = [
            "Sources/Views/HomeView.swift": "Start computes its rows with tokens of its own",
        ]
        private static let keeps = Pattern(#"= RadioStore\.(?:favorites|recents|manualStations|mostPlayed|isFavorite)\("#)

        @Test("a view that keeps stations or a star from the store hears when they change")
        func theKeepersListen() throws {
            let files = try Tree.shared.files(in: ["Sources/Views"]).filter { Self.otherWays[$0.path] == nil }
            Fence.eachFile(files, offenders: [.planted("favorites = RadioStore.favorites()")]) { file in
                Self.keeps.isFound(in: file.squeezed) && !file.squeezed.contains("publisher(for: .radioStationsChanged)")
                    ? ["keeps stations and does not hear .radioStationsChanged"] : []
            }
        }

        // MARK: A run of the catalog rows

        static func runFindings(_ file: TreeFile) -> [String] {
            guard let run = body(of: "func loadDiscovery(", in: file) else { return ["loadDiscovery is gone"] }
            var found: [String] = []
            func place(_ text: String) -> String.Index? { run.range(of: text)?.lowerBound }
            let region = place("regional = regionResult"), popular = place("switch step {")
            if region.flatMap({ region in popular.map { region < $0 } }) != true {
                found.append("a failed popular row takes the answer of the region with it")
            }
            if let states = place("await loadStates()"), let write = place("RadioStore.saveDiscovery("), states < write {
                if !run[states..<write].contains("isStillAsked(asked)") { found.append("after the wait for the regions a run writes unasked") }
            } else { found.append("the regions are asked at another place") }
            if let gate = place("guard AppStorageKeys.radioActive else {"), let end = run.range(of: "}", range: gate..<run.endIndex) {
                if run[gate..<end.lowerBound].contains("discoveryLoaded") { found.append("a run that asked nothing counts as loaded") }
            } else { found.append("the run asks no switch of the source") }
            if !run.contains("popularRows = RadioCountryRows() discoveryLoaded = false") {
                found.append("a run that empties the popular row leaves the pass closed")
            }
            return found
        }

        @Test("the region lands by itself, a run overtaken in a wait writes nothing, a closed source loads and books nothing")
        func theRunOfTheRows() throws {
            let file = try Tree.shared.file(Self.tab)
            Fence.eachFile([file], offenders: [
                file.replacing("regional = regionResult", with: ""),
                TreeFile(path: Self.tab, text: file.squeezed.replacingOccurrences(
                    of: "await loadStates() guard isStillAsked(asked) else { return }", with: "await loadStates()")),
                file.replacing("guard AppStorageKeys.radioActive else { return }",
                               with: "guard AppStorageKeys.radioActive else { discoveryLoaded = true; return }"),
                TreeFile(path: Self.tab, text: file.squeezed.replacingOccurrences(
                    of: "popularRows = RadioCountryRows() discoveryLoaded = false", with: "popularRows = RadioCountryRows()")),
            ], rule: Self.runFindings)
        }

        @Test("every catalog section of the tab asks whether the catalog can answer, and a switch turned on loads")
        func theSectionsAskTheSource() throws {
            let file = try Tree.shared.file(Self.tab)
            let forms = ["RadioCatalog.answers(isConnected: isOnline, sourceOn: settings.sourceOn)",
                         "owesPopular(isConnected: catalogAnswers",
                         "showsPopular(isConnected: catalogAnswers", "showsRegion(isConnected: catalogAnswers",
                         "showsGenres(isConnected: catalogAnswers", "some View { if !catalogAnswers {", ".onChange(of: settings)",
                         "if isActive { Task { await loadDiscovery() } } else { lastLoaded = nil }"]
            Fence.eachFile([file], offenders: forms.map {
                TreeFile(path: Self.tab, text: file.squeezed.replacingOccurrences(of: $0, with: "gone"))
            }) { file in
                forms.filter { !file.squeezed.contains($0) }.map { "without \($0)" }
            }
        }

        private static let saysOfTheRun = Pattern(#"\bif ([^{]*discovery(?:Stale|Failed|Loaded)[^{]*)\{"#)

        @Test("the tab says that the catalog loads or could not only while row and source are on")
        func theTabSaysNothingOfAClosedCatalog() throws {
            let file = try Tree.shared.file(Self.tab)
            let rule = "var catalogOn: Bool { catalogRowVisible && settings.sourceOn }"
            Fence.eachFile([file], offenders: [
                file.replacing("if discoveryStale && catalogOn &&", with: "if discoveryStale &&"),
                file.replacing("if discoveryFailed && catalogOn {", with: "if discoveryFailed {"),
                file.replacing("else if catalogOn && isOnline && !discoveryLoaded", with: "else if isOnline && !discoveryLoaded"),
                file.replacing(rule, with: "var catalogOn: Bool { true }"),
            ]) { file in
                guard let body = Self.body(of: "var body: some View", in: file) else { return ["the body is gone"] }
                let says = Self.saysOfTheRun.matches(in: body).map { $0[1] }
                return (says.isEmpty ? ["the body says nothing of the run"] : [])
                    + says.filter { !$0.contains("catalogOn") }.map { "says without asking: \($0)" }
                    + (file.squeezed.contains(rule) ? [] : ["row and source are not both asked"])
            }
        }

        // MARK: The way to the catalog

        /// The files that name its servers without asking the switch there.
        static let servers: [String: String] = [
            "Sources/Networking/RadioBrowserClient.swift": "the client: its one request asks the switch first",
            "Sources/Models/ExternalSources.swift": "names the hosts of the source, sends nothing",
        ]

        @Test("nobody sends to the station catalog past its switch: outside the client a server is taken only behind it")
        func theCatalogHasOneSwitch() throws {
            let names = ["RadioBrowserClient.mirrors", "api.radio-browser.info"]
            let files = try Tree.shared.shipped()
            Fence.eachFile(files.filter { Self.servers[$0.path] == nil }, offenders: [
                .planted("if let mirror = RadioBrowserClient.mirrors.first {"),
                .planted("let address = \"https://de1.api.radio-browser.info/json/stations\""),
            ]) { file in
                file.code.split(separator: "\n").filter { line in
                    names.contains { line.contains($0) } && !line.contains("catalogOn() ? RadioBrowserClient.mirrors.first : nil")
                }.map { "takes a server past the switch: \($0)" }
            }
            let client = try files.at("Sources/Networking/RadioBrowserClient.swift")
            let gate = "guard ExternalSources.isAllowed(ExternalSources.radioBrowser) else {"
            let loop = "for mirror in mirrors {"
            Fence.eachFile([client], offenders: [client.replacing(gate, with: "guard true else {"),
                                                 TreeFile(path: client.path, text: client.squeezed.replacingOccurrences(
                                                    of: "\(loop) \(gate) throw CancellationError() }",
                                                    with: "\(gate) throw CancellationError() } \(loop)")),
                                                 client.appending("func other() { for mirror in mirrors { send(mirror) } }")]) { file in
                let asks = file.squeezed.components(separatedBy: "in mirrors {")
                return asks.count == 2 && asks[1].hasPrefix(" " + gate) ? [] : ["the client sends past the switch"]
            }
        }

        // MARK: Way back in

        @Test("a line that says try again has a button that does")
        func tryAgainHasAButton() throws {
            try Fence.eachFile(Tree.shared.files(in: ["Sources/Views"]), offenders: [
                .planted("Text(\"Not loaded. Try again.\")\n    .font(.caption)"),
            ]) { file in
                file.lines.indices.filter { index in
                    let line = file.lines[index]
                    return line.contains("Text(\"") && line.lowercased().contains("try again.\")")
                        && !file.lines[index..<min(index + 4, file.lines.count)].contains { $0.contains("RetryPill(") }
                }.map { "line \($0 + 1) says try again and offers nothing" }
            }
        }

        @Test("the genre page and the picker of countries ask again when the network returns")
        func theyAskWhenTheNetworkReturns() throws {
            let files = try Tree.shared.files(["Sources/Views/Radio/RadioGenreView.swift", "Sources/Views/Radio/RadioComponents.swift"])
            Fence.eachFile(files, offenders: files.map { $0.replacing(".task(id:", with: ".task(other:") }) { file in
                file.code.split(separator: "\n").contains { $0.contains(".task(id:") && $0.contains("isOnline") }
                    ? [] : ["no task asks again when the network returns"]
            }
        }

        // MARK: Pictures

        @Test("a measured value of a picture is kept with the picture, and letters drawn into one keep its size")
        func picturesKeepTheirOwnMeasures() throws {
            try Fence.eachFile(Tree.shared.files(in: ["Sources/Views/Radio"]), offenders: [
                .planted("static let cache = NSCache<NSString, NSNumber>()"),
                .planted(".font: UIFontMetrics.default.scaledFont(for: font)"),
            ]) { file in
                ["NSCache<NSString, NSNumber>", "UIFontMetrics.default"].filter { file.code.contains($0) }
            }
        }

        @Test("the station page hands no icon of the catalog to a picture loader past the switch of Wikimedia")
        func iconsPassTheSwitch() throws {
            let page = try Tree.shared.file("Sources/Views/Radio/RadioStationDetailView.swift")
            let form = "cover: RadioLogoService.catalogIcon(of: station)"
            Fence.eachFile([page], offenders: [page.replacing(form, with: "cover: station.faviconURL.flatMap { URL(string: $0) }")]) { file in
                file.squeezed.contains(form) ? [] : ["the shared link loads the icon by itself"]
            }
        }

        // MARK: What a play says

        @Test("resolving a station is no play: it asks no stream and says no play")
        func resolvingIsNoPlay() throws {
            let file = try Tree.shared.file(Self.provider)
            let marks = ["compareICYName(", "RADIO play", "checkStream("]
            Fence.eachFile([file], offenders: [
                file.replacing("let streamURL = playedStream(of: station)\n        // One", with: "checkStream(of: station)\n        // One"),
                file.replacing("        checkStream(of: station)\n    }", with: "    }"),
            ]) { file in
                guard let resolving = Self.body(of: "func fetchItemDetail(", in: file),
                      let playing = Self.body(of: "func notePlaybackStarted(", in: file) else { return ["a function is gone"] }
                return marks.filter { resolving.contains($0) }.map { "resolving does \($0)" }
                    + (marks.contains { playing.contains($0) } ? [] : ["a play says nothing"])
            }
        }

        private static let open = Pattern(
            #"\\\((?:station\.name|expectedName|icyName[^,()]*|name|station\.id|stationID|itemId), privacy: \.public\)"#)

        @Test("the name of a station is not readable in the log, and its id never stands there bare")
        func stationsStayPrivate() throws {
            let files = try Tree.shared.files([Self.provider, "Sources/Networking/RadioDiagnostics.swift",
                                               "Sources/Networking/RadioLogoService.swift", "Sources/Views/Radio/RadioArtwork.swift",
                                               "Sources/Views/Radio/RadioComponents.swift"])
            Fence.eachFile(files, offenders: [
                .planted(#"log("tap \(station.name, privacy: .public)")"#), .planted(#"log("\(icyName ?? "-", privacy: .public)")"#),
                .planted(#"log("\(station.id, privacy: .public)")"#),
            ]) { file in Self.open.matches(in: file.code).map { "says \($0[0])" } }
        }
    }
}
