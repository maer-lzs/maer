// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// The page of the external sources is true only while it is complete,
    /// and its rules only while they are handed what they decide on.
    @Suite struct ExternalSourceFenceTests {
        static let sources = "Sources/Models/ExternalSources.swift"

        /// Data, no contact of the app's choosing: the feeds of the curated
        /// shows are content the person opens, and the guides of the server
        /// projects are addresses the browser opens.
        static let data: Set<String> = ["Sources/Models/HoerspielCuration.swift", "Sources/Models/ServerGuides.swift"]

        /// Hosts beside the page, each with its reason.
        static let beside: [String: String] = [
            "maer.fm": "the app's own site, in its user agent and its links",
            "api.pocketcasts.com": "the import from Pocket Casts, only when the person starts it",
            "refresh.pocketcasts.com": "the import from Pocket Casts, only when the person starts it",
            "cache.pocketcasts.com": "the import from Pocket Casts, only when the person starts it",
        ]

        /// The hosts a file names: in an address, or as the literal of a
        /// name with "host" in it.
        static func hosts(in code: String) -> Set<String> {
            var out = Set(code.matches(of: #/https:\/\/([A-Za-z0-9.\-]+)/#).map { String($0.output.1) }.filter { $0.contains(".") })
            if code.contains("Host") || code.contains("host") {
                out.formUnion(code.matches(of: #/[A-Za-z_]*[Hh]ost[A-Za-z_]*\s*[:=]\s*"([a-z0-9.\-]+\.[a-z]{2,})"/#).map { String($0.output.1) })
            }
            return out
        }

        /// A placeholder in a field or a seed, never contacted.
        static func isExample(_ host: String) -> Bool {
            let labels = host.split(separator: ".")
            return labels.contains("example") || labels.last == "invalid"
        }

        @Test("every host the code names stands on the page of the external sources, or beside it with its reason")
        func everyHostBelongsToASource() throws {
            let files = try Tree.shared.shipped()
            try Fence.wholeSet(files, offenders: [
                TreeFile(path: "Sources/Networking/X.swift", text: #"URL(string: "https://covers.unnamed.net/\(id)")"#),
                TreeFile(path: "Sources/Networking/X.swift", text: #"static let apiHost = "api.unnamed.net""#),
                try files.at(Self.sources).replacing("\"gutendex.com\"", with: "\"other.net\""),
                try files.at("Sources/Networking/PocketCastsClient.swift").replacing("cache.pocketcasts.com", with: "x"),
            ]) { files in
                var page = Set(try files.at(Self.sources).code.matches(of: #/"([a-z0-9.\-]+\.[a-z]{2,})"/#).map { String($0.output.1) })
                // The page names the mirror by its constant.
                if try files.at(Self.sources).code.contains("GutenbergRoute.mirrorHost"),
                   let route = files.first(where: { $0.name == "GutenbergRoute.swift" }),
                   let mirror = route.code.firstMatch(of: #/mirrorHost\s*=\s*"([a-z0-9.\-]+)"/#) {
                    page.insert(String(mirror.output.1))
                }
                var named: Set<String> = [], found: [String] = []
                for file in files where !Self.data.contains(file.path) {
                    let hosts = Self.hosts(in: file.code)
                    named.formUnion(hosts)
                    for host in hosts.sorted() where !page.contains(host) && Self.beside[host] == nil && !Self.isExample(host) {
                        found.append("\(file.path): \(host) stands on no page")
                    }
                }
                found += Self.beside.keys.filter { !named.contains($0) }.sorted().map { "\($0) stands beside the page and nowhere in the code" }
                return found
            }
        }

        /// The data files hold addresses and nothing that could ask them.
        @Test("the files whose hosts are data open no connection")
        func theDataFilesOpenNoConnection() throws {
            let files = try Tree.shared.files(Self.data.sorted())
            Fence.eachFile(files, offenders: [files[0].appending("\nlet answer = try await URLSession.shared.data(from: url)"),
                                              files[1].appending("\nlet answer = try await HTTP.data(from: url)")]) { file in
                ["URLSession", "HTTP.", "NWConnection", "RequestRetryPolicy"].filter(file.code.contains).map { "names \($0)" }
            }
        }

        /// Whether a build carries a key for PodcastIndex differs from one
        /// machine to the next. The rules take the fact, the page hands it
        /// in, and a witness names it.
        @Test("the rules of the sources read no fact themselves and take it without a default")
        func theRulesTakeTheFact() throws {
            let rules = try Tree.shared.file(Self.sources)
            let forms = ["func isSwitchable(podcastIndexConfigured: Bool)", "static func switchable(podcastIndexConfigured: Bool)",
                         "podcastIndexConfigured: Bool, note: (Bool, String) -> Void) {"]
            for form in forms { #expect(rules.squeezed.contains(form), "the rule has another form: \(form)") }
            Fence.eachFile(try Tree.shared.sources(), offenders: [
                rules.appending("\nlet configured = AppStorageKeys.podcastIndexConfigured"),
                rules.appending("\nimport Security"),
                rules.replacing("switchable(podcastIndexConfigured: Bool)", with: "switchable(podcastIndexConfigured: Bool = true)"),
            ]) { file in
                var found: [String] = []
                if file.squeezed.contains("podcastIndexConfigured: Bool =") { found.append("the fact has a default") }
                if file.path == Self.sources {
                    found += ["AppStorageKeys.podcastIndexConfigured", "KeychainStore", "import Security"]
                        .filter(file.code.contains).map { "reads \($0)" }
                }
                return found
            }
        }

        @Test("no witness hands in the fact of the machine it runs on")
        func noWitnessReadsTheFactOfItsMachine() throws {
            let offender = TreeFile(path: "MaerTests/X.swift",
                                    text: "ExternalSources.switchable(podcastIndexConfigured: AppStorageKeys.podcastIndexConfigured)")
            let files = try Tree.shared.files(in: ["MaerTests"])
            #expect(files.contains { $0.code.contains("ExternalSources.switchable(podcastIndexConfigured:") }, "no witness asks the rule")
            Fence.eachFile(files, offenders: [offender]) { file in
                file.squeezed.matches(of: #/(?:disableAll|[sS]witchable)\([^)]*podcastIndexConfigured: AppStorageKeys/#)
                    .map { "hands in the fact of the machine: \($0.output)" }
            }
        }
    }
}
