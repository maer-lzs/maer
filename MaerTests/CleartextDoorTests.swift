// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// Every way a source sends asks for the consent at its own door, and a
/// server's own headers travel to a public plain http address only with it.
struct CleartextDoorTests {
    /// What sends from a source's code.
    static let sendingCalls = ["HTTP.data(", "HTTP.SignInFlow(", "HTTP.upload(", "RequestRetryPolicy.fetch(", "URLSession("]

    /// Every function of a text with its head (from `func` to the opening
    /// brace) and its body, read to its matching brace.
    static func functions(in text: String) -> [(name: String, head: String, body: String)] {
        var found: [(name: String, head: String, body: String)] = []
        var search = text.startIndex
        while let head = text.range(of: "func ", range: search..<text.endIndex) {
            search = head.upperBound
            let rest = text[head.upperBound...]
            let name = String(rest.prefix { $0.isLetter || $0.isNumber || $0 == "_" })
            guard let open = rest.firstIndex(of: "{") else { break }
            var depth = 0
            var index = open
            var end: String.Index?
            while index < text.endIndex {
                if text[index] == "{" { depth += 1 }
                if text[index] == "}" { depth -= 1; if depth == 0 { end = index; break } }
                index = text.index(after: index)
            }
            guard let end else { break }
            found.append((name, String(text[head.lowerBound..<open]), String(text[open...end])))
        }
        return found
    }

    @Test("the reader of functions: a body to its matching brace, nested braces read through")
    func theReaderReadsFunctions() {
        let text = "func a() { if x { y() } HTTP.data(r) }\nfunc b() { z() }"
        let read = Self.functions(in: text)
        #expect(read.map(\.name) == ["a", "b"])
        #expect(read.first?.body == "{ if x { y() } HTTP.data(r) }")
        #expect(Self.functions(in: "func c(x: Int) -> URL? { nil }").first?.head == "func c(x: Int) -> URL? ")
    }

    /// The clients whose addresses carry the sign-in to the player and the
    /// picture loader.
    static let addressBuilders = ["Sources/Networking/APIClient.swift", "Sources/Networking/SubsonicClient.swift",
                                  "Sources/Networking/JellyfinClient.swift"]

    @Test("Fence: every function of a client that builds an address on the server's base asks for the consent", .needsTheSources)
    func everyAddressAsks() throws {
        var silent: [String] = []
        var building = 0
        for path in Self.addressBuilders {
            let text = SyncContractFenceTests.stripped(try String(contentsOf: SourceTree.root.appendingPathComponent(path), encoding: .utf8))
            for function in Self.functions(in: text) where function.head.contains("-> URL?")
                && (function.body.contains("baseURL") || function.body.contains("base()")) {
                building += 1
                if !function.body.contains("CleartextConsent.mayReach(") {
                    silent.append("\((path as NSString).lastPathComponent) \(function.name)")
                }
            }
        }
        // Five since the cover and the author image share one token address.
        #expect(building >= 5, "the fence read too few builders: \(building)")
        #expect(silent.isEmpty, "an address with the sign-in is built without asking: \(silent)")
    }

    @Test("the stream and picture addresses of a public plain address exist only with the consent; over https always")
    func theMediaAddressesAsk() throws {
        let host = "media-\(UUID().uuidString.prefix(8).lowercased()).example.com"
        let open = try #require(URL(string: "http://\(host)"))
        let abs = APIClient(baseURL: open)
        let sub = try #require(SubsonicClient(serverURL: "http://\(host)/sub", username: "hoerer", password: "feldwert-9"))
        let jelly = JellyfinClient(serverURL: "http://\(host)", username: "hoerer", password: nil, deviceId: "d-media",
                                   accessToken: Secret("marke-7"), userId: "u")
        func all() -> [URL?] {
            [abs.streamURL(forContentPath: "/api/items/b/file/1"), abs.coverURL(forItemId: "b"),
             abs.authorImageURL(authorId: "a"), sub.mediaURL("stream", ["id": "s"]),
             jelly.streamURL(songId: "s"), jelly.imageURL(itemId: "i", maxWidth: 100)]
        }
        #expect(all().allSatisfy { $0 == nil }, "addresses without the consent: \(all().compactMap { $0?.host })")
        for address in [open.absoluteString, "http://\(host)/sub"] { CleartextConsent.give(address) }
        defer { for address in [open.absoluteString, "http://\(host)/sub"] { CleartextConsent.forget(address) } }
        #expect(all().allSatisfy { $0 != nil }, "the consent gave no address")
        let safe = APIClient(baseURL: try #require(URL(string: "https://safe-\(host)")))
        #expect(safe.streamURL(forContentPath: "/api/items/b/file/1") != nil, "https asked for a consent")
    }

    /// The code of the sources that send, the sign-in of the form, and the
    /// renewal of the account's access.
    static let doors = ["Sources/Networking/APIClient.swift", "Sources/Networking/SubsonicClient.swift",
                        "Sources/Networking/JellyfinClient.swift", "Sources/Networking/GPodderClient.swift",
                        "Sources/Networking/PinchflatClient.swift", "Sources/ViewModels/AuthViewModel.swift",
                        "Sources/Networking/TokenRenewal.swift"]

    @Test("every function of a source that sends asks for the consent in its own body", .needsTheSources)
    func everySendingFunctionAsks() throws {
        var silent: [String] = []
        var sending = 0
        for path in Self.doors {
            let text = SyncContractFenceTests.stripped(try String(contentsOf: SourceTree.root.appendingPathComponent(path), encoding: .utf8))
            for function in Self.functions(in: text) where Self.sendingCalls.contains(where: function.body.contains) {
                sending += 1
                if !function.body.contains("CleartextConsent.mayReach(") {
                    silent.append("\((path as NSString).lastPathComponent) \(function.name)")
                }
            }
        }
        #expect(sending >= 8, "the fence read too few doors: \(sending)")
        #expect(silent.isEmpty, "a door sends without asking: \(silent)")
    }

    @Test("the sign-in of Audiobookshelf sends nothing to a public plain address without the consent")
    func theSignInAsks() async throws {
        let base = try #require(URL(string: "http://signin-\(UUID().uuidString.prefix(8).lowercased()).example.com"))
        await #expect(throws: CleartextRefusal.self) {
            _ = try await APIClient(baseURL: base).login(username: "hoerer", password: "geheim-42")
        }
    }

    @Test("a server's own headers go out only where the consent allows: never to a public plain address without it")
    func theHeadersFollowTheConsent() throws {
        func entry(_ address: String) throws -> ServerHeaderRule.Entry {
            ServerHeaderRule.Entry(base: try #require(URL(string: address)), headers: [.init(name: "X-Gate", value: "v")])
        }
        let all = [try entry("https://safe.example.com"), try entry("http://open.example.com"),
                   try entry("http://192.168.1.20"), try entry("http://agreed.example.com")]
        let kept = ServerHeaderRule.consented(all) { $0 != "http://open.example.com" }
        #expect(kept.map(\.base.absoluteString) == ["https://safe.example.com", "http://192.168.1.20", "http://agreed.example.com"],
                "kept: \(kept.map(\.base.absoluteString))")
    }

    @Test("all four ways out read the consented list, the form reads the whole table", .needsTheSources)
    func theWaysOutReadTheConsentedList() throws {
        let headers = try FetchAnswerTests.squeezedSource("Sources/Networking/ServerHeaders.swift")
        #expect(headers.contains("static func apply(to request: inout URLRequest) { guard let entries = outgoing() else { return }"),
                "the door reads the whole table")
        #expect(headers.contains("ServerHeaderRule.consented("), "the list is not filtered")
        #expect(headers.contains("static func stored(for base: URL) -> [ServerHeaderRule.Header]? { guard let entries = entries() else { return nil }"),
                "the form no longer sees every header")
        let stream = try #require(headers.range(of: "static func stream(for url: URL"))
        #expect(headers[stream.upperBound...].prefix(200).contains("outgoing()"), "the stream reads the whole table")
        #expect(try FetchAnswerTests.squeezedSource("Sources/Networking/Retry.swift").contains("ServerHeaders.outgoing()"),
                "the retried way reads the whole table")
        #expect(try FetchAnswerTests.squeezedSource("Sources/Networking/FileDownloader.swift").contains("ServerHeaders.outgoing()"),
                "the downloads read the whole table")
    }

    @Test("Fence: no way out reads the whole table; only the list of the ways out, the keychain's check and the form do", .needsTheSources)
    func noWayOutReadsTheWholeTable() throws {
        let texts = ProjectFileIntegrityTests.sourceTexts(in: ["Sources"])
        let outside = texts.filter { $0.name != "ServerHeaders.swift" && SyncContractFenceTests.stripped($0.text).contains("ServerHeaders.entries(") }
        #expect(outside.isEmpty, "a way out reads the whole table: \(outside.map(\.name))")
        let headers = SyncContractFenceTests.stripped(try String(
            contentsOf: SourceTree.root.appendingPathComponent("Sources/Networking/ServerHeaders.swift"), encoding: .utf8))
        let readers = Self.functions(in: headers)
            .filter { $0.body.contains("entries()") || $0.body.contains("entries(now:") }
            .map(\.name)
        #expect(Set(readers) == ["outgoing", "admit", "stored"], "the whole table is read by \(readers.sorted())")
    }

    @Test("a refusal for want of the consent is its own case with a line in the log", .needsTheSources)
    func theRefusalIsItsOwnCase() throws {
        let sentence = try FetchAnswerTests.squeezedSource("Sources/Models/ErrorSentence.swift")
        #expect(sentence.contains("as? CleartextRefusal"), "the refusal falls into the fallback unseen")
        #expect(ErrorSentence.of(CleartextRefusal(host: "x.example.com"))
                == String(localized: "This server is reached without encryption. Please confirm it briefly in the settings."),
                "the refusal says the fallback")
    }
}
#endif
