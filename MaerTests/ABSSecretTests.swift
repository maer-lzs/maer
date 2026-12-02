// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The Audiobookshelf token is held as `Secret`: describing, dumping or
/// reflecting the client or a decoded login answer shows no value. It
/// comes out only at its doors: the `Bearer` header (requests and the
/// stream), the media addresses (covers, author images) and the keychain
/// after a sign-in.
struct ABSSecretTests {
    private let token = "abs-tok-7"

    /// Every way a value is turned into text without asking for it.
    private func shown(_ subject: Any) -> [String] {
        var dumped = ""
        dump(subject, to: &dumped)
        let children = Mirror(reflecting: subject).children.map { String(describing: $0.value) }
        return [String(describing: subject), String(reflecting: subject), dumped] + children
    }

    @Test("an Audiobookshelf client shows its token neither described, nor dumped, nor reflected")
    func aClientHidesItsToken() throws {
        let client = APIClient(baseURL: try #require(URL(string: "https://abs.example.test")), token: "abs-tok-7")
        for text in shown(client) { #expect(!text.contains(token), "the token shows: \(text)") }
        #expect(shown(client).joined().contains("abs.example.test"), "the address still shows")
    }

    @Test("a decoded login answer hides both tokens and reads them as sent")
    func aLoginAnswerHidesItsTokens() throws {
        let json = Data(#"{"user":{"token":"abs-tok-7","accessToken":"abs-acc-7"}}"#.utf8)
        let answer = try JSONDecoder().decode(LoginResponse.self, from: json)
        for text in shown(answer) {
            #expect(!text.contains(token), "the token shows: \(text)")
            #expect(!text.contains("abs-acc-7"), "the access token shows: \(text)")
        }
        #expect(answer.user.token == "abs-tok-7")
        #expect(answer.user.accessToken == "abs-acc-7")
    }

    @Test("the token rides in the Bearer header of the stream and in the query of the covers and author images")
    func theTokenReachesItsDoors() throws {
        let client = APIClient(baseURL: try #require(URL(string: "https://abs.example.test")), token: "abs-tok-7")
        let stream = try #require(client.streamURL(forContentPath: "/api/items/1/file/2"))
        #expect(client.streamAuthHeaders(forItemId: "1", to: stream)?["Authorization"] == "Bearer abs-tok-7")
        for url in [client.coverURL(forItemId: "li_1"), client.authorImageURL(authorId: "aut_1")] {
            let built = try #require(url)
            let items = try #require(URLComponents(url: built, resolvingAgainstBaseURL: false)?.queryItems)
            #expect(items.first { $0.name == APIClient.mediaTokenName }?.value == "abs-tok-7", "\(built)")
        }
        let without = APIClient(baseURL: try #require(URL(string: "https://abs.example.test")), token: nil)
        #expect(without.streamAuthHeaders.isEmpty)
        let bare = try #require(without.coverURL(forItemId: "li_1"))
        #expect(URLComponents(url: bare, resolvingAgainstBaseURL: false)?.queryItems?.contains { $0.name == APIClient.mediaTokenName } != true)
    }
}
#endif
