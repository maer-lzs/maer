// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import SwiftUI

/// The line a source's address says when it is reached over plain http
/// across the open internet (`CleartextAddress`); nothing at all inside a
/// home network, in a mesh, or over https.
struct CleartextHint: View {
    let address: String

    var body: some View {
        if CleartextAddress.reach(of: address) == .public {
            HintLine(systemImage: "lock.open") {
                Text("This connection is not encrypted. Your password and what you play can be read on the way.")
            }
            .accessibilityIdentifier("cleartext-hint")
        }
    }
}

/// The button that gives the consent to an address's origin and goes on: in
/// the question before a login, and in the form of a station's sign-in,
/// which says the sentence itself.
struct CleartextSendAnyway: View {
    static let feedSentence: LocalizedStringKey = "This feed is reached over http, so its login is sent unencrypted."
    static let stationSentence: LocalizedStringKey = "This station is reached over http, so its login is sent unencrypted."

    let address: String?
    let send: () -> Void

    var body: some View {
        Button("Send Anyway") {
            if let address { CleartextConsent.giveOrigin(address) }
            send()
        }
        .accessibilityIdentifier("cleartext-feed-login-anyway")
    }
}

extension View {
    /// The one question before a sign-in at a public http address: only
    /// „Sign In Anyway“ sends, and it is the one place that gives the
    /// consent for this exact address; „Cancel“ leaves the form as it is.
    func cleartextSignInQuestion(isPresented: Binding<Bool>, address: String,
                                 signIn: @escaping () -> Void) -> some View {
        alert("Sign in without encryption?", isPresented: isPresented) {
            Button("Sign In Anyway") {
                CleartextConsent.give(address)
                signIn()
            }
            .accessibilityIdentifier("cleartext-sign-in-anyway")
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This server is reached over http, so your password is sent unencrypted.")
        }
    }

    /// The one question before a feed's login goes to a public http
    /// address: „Send Anyway“ gives the consent to the address's origin
    /// (scheme, host and port), so every feed there is covered; „Cancel“
    /// gives none and says so through `answer(false)`. The address is the
    /// feed's or the origin's; nil hides the question. `message` names what
    /// is reached there.
    func cleartextFeedLoginQuestion(address: Binding<String?>, message: LocalizedStringKey = CleartextSendAnyway.feedSentence,
                                    answer: @escaping (Bool) -> Void) -> some View {
        alert("Send the login without encryption?", isPresented: Binding(
            get: { address.wrappedValue != nil }, set: { if !$0 { address.wrappedValue = nil } })) {
            CleartextSendAnyway(address: address.wrappedValue) {
                address.wrappedValue = nil
                answer(true)
            }
            Button("Cancel", role: .cancel) {
                address.wrappedValue = nil
                answer(false)
            }
        } message: {
            Text(message)
        }
    }
}
