// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import AuthenticationServices
import SwiftUI

/// The first screen is the EXPLANATION, not a slideshow: one sentence about
/// what Mär is, then the map of areas with one line each about what it needs.
/// What you tap away you have not read. So there is nothing to tap away.
///
/// "Start without a server" is the equal choice beside the map, so it stands
/// in a bar pinned to the bottom edge: visible without scrolling on every
/// phone size and text size, however many rows the map carries. The ABS help
/// texts live behind "Audiobooks".
struct SetupView: View {
    @ObservedObject var viewModel: AuthViewModel

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("Mär is a home for audiobooks, music, podcasts, radio and open catalogs: your own servers and the open net in one app.")
                        .font(.callout)
                }

                SourceMapCard(facts: { .current }) { area in
                    AnyView(SourceAreaPage(area: area, absDestination: {
                        AnyView(ABSLoginPage(viewModel: viewModel))
                    }))
                }

                ServerGuidesSection()

                // What the pinned button gets, named in full: not podcasts alone.
                Section {} footer: {
                    Text("Radio, podcasts and the open catalogs are there right away, no account needed. Audiobookshelf, a music server or podcast sync can be added anytime in Settings. Connecting to a server on your home network may ask for local-network permission.")
                }
            }
            // The FIRST screen must not be branded as an ABS login. Mär does
            // not begin behind an ABS server.
            .navigationTitle(Text(verbatim: "Mär"))
            // The EQUAL second path. A row at the end of the form slides below
            // the fold as soon as the map grows, and a lazy form does not even
            // build it there; the bar keeps it on the first screen.
            .pinnedToBottom {
                Button {
                    AppStorageKeys.serverlessModeValue = true
                } label: {
                    Text("Start without a server")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .padding(.horizontal)
                .padding(.bottom, 8)
                // Locale-independent handle for the UI-test harness.
                .accessibilityIdentifier("start-serverless")
            }
        }
        .softTopScrollEdge()
        // The first screen carries the rows of the settings (the map of
        // areas, the guides) outside the settings sheet: they keep the
        // title's edge at an accessibility size, as there.
        .labelStyle(RowLabelStyle())
    }
}

private extension View {
    /// A bar at the bottom edge that the content scrolls behind. The bar
    /// with its scroll edge exists from iOS 26. Below it the inset keeps the
    /// place but brings no ground of its own: measured on iOS 18.6
    /// (01.10.2026), the list ran on underneath and the translucent button
    /// sat on top of a row's text. So the inset carries the bar material,
    /// full width and down to the bottom edge, with a little room above the
    /// button.
    @ViewBuilder
    func pinnedToBottom<Bar: View>(@ViewBuilder _ bar: () -> Bar) -> some View {
        if #available(iOS 26.0, *) {
            safeAreaBar(edge: .bottom, content: bar)
        } else {
            safeAreaInset(edge: .bottom) {
                bar()
                    .padding(.top, 8)
                    .frame(maxWidth: .infinity)
                    .background(.bar)
            }
        }
    }
}

/// The Audiobookshelf login. The ONE form for it, behind "Audiobooks" during
/// the first run and behind "Connect" in the settings. The ABS-specific help
/// (web interface, API keys, token expiry) sits with it, not on a screen that
/// is supposed to explain the whole app.
struct ABSLoginForm: View {
    @ObservedObject var viewModel: AuthViewModel

    private var hasCredentials: Bool {
        Self.hasCredentials(viewModel.loginMode, username: viewModel.username,
                            password: viewModel.password, token: viewModel.apiToken)
    }

    /// Whether the fields hold what the way of signing in asks for: a user or
    /// a token of only spaces is none, a password counts as typed.
    nonisolated static func hasCredentials(_ mode: AuthViewModel.LoginMode, username: String,
                                           password: String, token: String) -> Bool {
        switch mode {
        case .password: return !SourcePageWrite.typed(username).isEmpty && !password.isEmpty
        case .token: return !SourcePageWrite.typed(token).isEmpty
        }
    }

    @Environment(\.webAuthenticationSession) private var webAuthenticationSession
    /// The question before a sign-in at a public http address, per way.
    @State private var askingConnect = false
    @State private var askingSSO = false
    @State private var headers = CustomHeadersDraft()

    /// The server's offer of single sign-on, for the address in the field.
    private var ssoOffer: ABSSignInMethods? {
        guard let read = viewModel.signInMethods, read.address == viewModel.serverURLString,
              read.methods.offersSSO else { return nil }
        return read.methods
    }

    var body: some View {
        Group {
            Section {
                CredentialField.serverURL("e.g. audio.example.com",
                                          text: $viewModel.serverURLString,
                                          id: "setup-url",
                                          service: .audiobookshelf,
                                          asksBeforeCleartext: true)
            } header: {
                Text("Server")
            } footer: {
                CleartextHint(address: viewModel.serverURLString)
            }

            Section {
                Picker("Sign-in method", selection: $viewModel.loginMode) {
                    Text("Password").tag(AuthViewModel.LoginMode.password)
                    Text("API Token").tag(AuthViewModel.LoginMode.token)
                }
                .pickerStyle(.segmented)

                switch viewModel.loginMode {
                case .password:
                    CredentialField.username("Username", text: $viewModel.username,
                                             id: "setup-username")
                    CredentialField.secret("Password", text: $viewModel.password,
                                           id: "setup-password")
                case .token:
                    CredentialField.secret("API Token", text: $viewModel.apiToken,
                                           id: "setup-token", kind: .key)
                }
            } header: {
                Text("Sign In")
            } footer: {
                if viewModel.loginMode == .token {
                    Text("Found in the Audiobookshelf web interface under Settings → Users → open your account (or Settings → API Keys on newer versions).")
                } else {
                    Text("Your Audiobookshelf account credentials. On servers with the new token system, playback may sign out when the token expires. Use an API key there instead.")
                }
            }

            CustomHeadersSection(address: viewModel.serverURLString, saved: { viewModel.savedAddress }, idPrefix: "setup", draft: $headers)

            if let error = viewModel.errorMessage {
                Section {
                    Text(error).foregroundStyle(.red)
                        .accessibilityIdentifier("setup-error")
                    LocalNetworkSettingsButton(message: error)
                }
            }

            Section {
                Button {
                    if CleartextAddress.asksBeforeSignIn(viewModel.serverURLString) { askingConnect = true } else { connect() }
                } label: {
                    actionRow {
                        if AuthViewModel.showsProgress(.connect, running: viewModel.running) {
                            ProgressView()
                        } else {
                            Text("Connect")
                        }
                    }
                }
                .disabled(viewModel.isLoading || SourcePageWrite.typed(viewModel.serverURLString).isEmpty || !hasCredentials)
                .accessibilityIdentifier("abs-connect")
            }

            // The single sign-on is a button of its own under Connect, in
            // the same form, and only when the server offers it.
            if let methods = ssoOffer {
                Section {
                    Button {
                        if CleartextAddress.asksBeforeSignIn(viewModel.serverURLString) { askingSSO = true } else { connectWithSSO() }
                    } label: {
                        actionRow {
                            if AuthViewModel.showsProgress(.singleSignOn, running: viewModel.running) {
                                ProgressView()
                            } else if let text = methods.ssoButtonText {
                                Text(verbatim: text)
                            } else {
                                Text("Sign in with SSO")
                            }
                        }
                    }
                    .disabled(viewModel.isLoading)
                    .accessibilityIdentifier("abs-sso")
                }
            }
        }
        // The server is asked for its ways of signing in when the form
        // appears with an address and when an address is submitted.
        .task { await viewModel.checkSignInMethods() }
        .onSubmit { Task { await viewModel.checkSignInMethods() } }
        .cleartextSignInQuestion(isPresented: $askingConnect, address: viewModel.serverURLString) { connect() }
        .cleartextSignInQuestion(isPresented: $askingSSO, address: viewModel.serverURLString) { connectWithSSO() }
    }

    /// A press gets the answer of now, even during the rest after a refused
    /// connection, and signs in with the headers on the screen.
    private func connect() {
        headers.trying(at: viewModel.serverURLString) {
            Task {
                await LookupOccasion.deliberate { await viewModel.connect() }
                ServerHeaders.finishAttempt(signedIn: false)
            }
        }
    }

    private func connectWithSSO() {
        let window = SystemSignInWindow(session: webAuthenticationSession)
        headers.trying(at: viewModel.serverURLString) {
            Task {
                await LookupOccasion.deliberate { await viewModel.connectWithSSO(window: window) }
                ServerHeaders.finishAttempt(signedIn: false)
            }
        }
    }

    /// The one shape of an action row of the form: its label centred
    /// across the row.
    private func actionRow<Label: View>(@ViewBuilder _ label: () -> Label) -> some View {
        HStack {
            Spacer()
            label()
            Spacer()
        }
    }
}

/// The login form as a page. Pushed from the map during the first run and
/// presented from the source page later.
struct ABSLoginPage: View {
    @ObservedObject var viewModel: AuthViewModel

    var body: some View {
        Form { ABSLoginForm(viewModel: viewModel) }
            .navigationTitle(Text(verbatim: "Audiobookshelf"))
            .navigationBarTitleDisplayMode(.inline)
    }
}
