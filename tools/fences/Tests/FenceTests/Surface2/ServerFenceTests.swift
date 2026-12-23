// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// The addresses of the server guides are for the browser: no client of
    /// the app names a project's host.
    @Suite struct GuideHostFenceTests {
        private static let guides = "Sources/Models/ServerGuides.swift"

        /// A file that can open a connection: one in a network folder, or one
        /// that names a session or builds a request.
        static func isClient(_ file: TreeFile) -> Bool {
            file.path.hasPrefix("Sources/Networking/") || file.path.hasPrefix("Sources/Providers/")
                || file.code.contains("URLSession") || file.code.contains("URLRequest(")
        }

        /// The hosts of all addresses in the guides.
        static func hosts(in file: TreeFile) -> Set<String> {
            Set(file.code.components(separatedBy: "https://").dropFirst().map { String($0.prefix { $0 != "/" && $0 != "\"" }) })
        }

        @Test("no client names a host of the guides")
        func clientsNeverCallProjectHosts() throws {
            Fence.wholeSet(try Tree.shared.sources(), offenders: [
                TreeFile(path: "Sources/Networking/X.swift", text: "let url = \"https://www.navidrome.org/api\""),
                TreeFile(path: "Sources/Views/X.swift", text: "let ask = URLRequest(url: URL(string: \"https://jellyfin.org\")!)"),
                TreeFile(path: Self.guides, text: ""),
            ]) { files in
                let hosts = files.filter { $0.path == Self.guides }.reduce(into: Set<String>()) { $0.formUnion(Self.hosts(in: $1)) }
                if !hosts.isSuperset(of: ["www.navidrome.org", "jellyfin.org", "github.com"]) { return ["the hosts of the guides were not read"] }
                let clients = files.filter { $0.path != Self.guides && Self.isClient($0) }
                var found = clients.flatMap { file in hosts.filter { file.code.contains("https://" + $0) }.map { "\(file.path): \($0)" } }
                for name in ["Artwork.swift", "CatalogClients.swift"] where !clients.contains(where: { $0.name == name }) {
                    found.append("\(name) was not read as a client")
                }
                return found
            }
        }

        @Test("a view that shows a link is no client")
        func theClients() {
            #expect(!Self.isClient(TreeFile(path: "Sources/Views/B.swift", text: "Link(\"Guide\", destination: url)")))
            #expect(Self.isClient(TreeFile(path: "Sources/Networking/A.swift", text: "let d = try await HTTP.data(for: r)")))
        }
    }
}
