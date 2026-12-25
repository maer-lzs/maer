// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The Jellyfin password, its access token and the Quick Connect secret are
/// held as `Secret`: describing, dumping or reflecting the client or a
/// decoded answer shows no value. They come out only at their doors: the
/// header, the address of a stream, the body of the sign-in, the Quick Connect
/// request, the keychain after a sign-in and the field of the settings.
struct JellyfinSecretTests {
    private let password = "jf-pass-7"
    private let token = "jf-tok-7"

    /// Every way a value is turned into text without asking for it.
    private func shown(_ subject: Any) -> [String] {
        var dumped = ""
        dump(subject, to: &dumped)
        let children = Mirror(reflecting: subject).children.map { String(describing: $0.value) }
        return [String(describing: subject), String(reflecting: subject), dumped] + children
    }

    @Test("a Jellyfin client shows neither its password nor its token, described, dumped or reflected")
    func aClientHidesItsSecrets() {
        let client = JellyfinClient(serverURL: "https://jellyfin.example.test", username: "hoerer",
                                    password: "jf-pass-7", deviceId: "dev1", accessToken: "jf-tok-7", userId: "u1")
        for text in shown(client) {
            #expect(!text.contains(password), "the password shows: \(text)")
            #expect(!text.contains(token), "the token shows: \(text)")
        }
        #expect(shown(client).joined().contains("hoerer"), "the name still shows")
    }

    @Test("a decoded sign-in answer hides its token and reads it as sent")
    func aSignInAnswerHidesItsToken() throws {
        let json = Data(#"{"AccessToken":"jf-tok-7","User":{"Id":"u1","Name":"hoerer"}}"#.utf8)
        let answer = try JSONDecoder().decode(JFAuthResponse.self, from: json)
        for text in shown(answer) { #expect(!text.contains(token), "the token shows: \(text)") }
        #expect(answer.accessToken == "jf-tok-7")
        #expect(answer.user?.id == "u1")
    }

    @Test("a decoded Quick Connect state hides its secret, shows its code and reads the secret as sent")
    func aQuickConnectStateHidesItsSecret() throws {
        let json = Data(#"{"Secret":"jf-qc-7","Code":"123456","Authenticated":false}"#.utf8)
        let state = try JSONDecoder().decode(JFQuickConnectState.self, from: json)
        for text in shown(state) { #expect(!text.contains("jf-qc-7"), "the secret shows: \(text)") }
        #expect(shown(state).joined().contains("123456"), "the code still shows")
        #expect(state.secret == "jf-qc-7")
    }
}
#endif
