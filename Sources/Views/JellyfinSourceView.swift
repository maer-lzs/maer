// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import SwiftUI
import OSLog

/// Configure a Jellyfin server as the music source (Etappe 2). Same pattern
/// as the Subsonic source page: server/user/password, test the connection,
/// switch it on. Sign-in exchanges the password for an access token that is
/// stored in the keychain (with the password, for silent re-auth).
struct JellyfinSourceView: View {
    @State private var serverURL = AppStorageKeys.jellyfinServerURLValue
    @State private var username = AppStorageKeys.jellyfinUsernameValue
    @State private var password = SecretField(Self.secret.field)
    @State private var enabled = AppStorageKeys.jellyfinEnabledValue
    /// The switch as the page found it; only a move on the page is written.
    @State private var enabledAtOpen = AppStorageKeys.jellyfinEnabledValue

    @State private var isTesting = false
    @State private var statusMessage: String?
    @State private var statusIsError = false
    /// The server at the typed address answered that it offers Quick Connect.
    @State private var quickConnectOffered = false
    /// The code shown while a Quick Connect sign-in waits for approval.
    @State private var quickConnectCode: String?
    @State private var quickConnectTask: Task<Void, Never>?
    /// The question before a sign-in at a public http address, and the
    /// action it holds until „Sign In Anyway“.
    @State private var askingCleartext = false
    @State private var cleartextSignIn: (() -> Void)?
    @State private var headers = CustomHeadersDraft()

    private func signInAsking(_ action: @escaping () -> Void) {
        guard CleartextAddress.asksBeforeSignIn(serverURL) else { return action() }
        cleartextSignIn = action
        askingCleartext = true
    }

    var body: some View {
        Form {
            Section {
                CredentialField.serverURL("Server URL", text: $serverURL,
                                          id: "jellyfin-url",
                                          service: .jellyfin,
                                          asksBeforeCleartext: true)
                CredentialField.username("Username", text: $username,
                                         id: "jellyfin-username")
                CredentialField.secret("Password", text: $password.typing,
                                       id: "jellyfin-password")
                if password.wasLeft {
                    Text(SecretField.leftSentence)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("jellyfin-secret-left")
                }
                // Another address, user or password stays a draft until the
                // person signs in; below the fields, since it may be any.
                if hasDraft {
                    Text("Not saved yet.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("jellyfin-draft-note")
                } else if statusMessage == nil {
                    ServerMovedLine(servers: [AppStorageKeys.jellyfinServerURLValue])
                }
            } header: {
                Text("Jellyfin Server")
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Example: https://jellyfin.example.com. Sign-in stores an access token in the keychain.")
                    CleartextHint(address: serverURL)
                }
            }

            // A sign-in under way stays on the page, with its code and its
            // cancel, also when another address without an offer is typed.
            if quickConnectOffered || quickConnectTask != nil {
                Section {
                    if let quickConnectCode {
                        Text(verbatim: quickConnectCode)
                            .font(.largeTitle.monospacedDigit().weight(.semibold))
                            .textSelection(.enabled)
                            .accessibilityIdentifier("jellyfin-quick-connect-code")
                        Text("In Jellyfin, where you are signed in, open Quick Connect and enter this code.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        Button("Cancel", role: .cancel) { quickConnectTask?.cancel() }
                    } else {
                        Button {
                            signInAsking { headers.trying(at: serverURL) { startQuickConnect() } }
                        } label: {
                            Label("Sign in with Quick Connect", systemImage: "qrcode")
                        }
                        .disabled(!Self.startsQuickConnect(running: quickConnectTask != nil, isTesting: isTesting))
                        .accessibilityIdentifier("jellyfin-quick-connect")
                    }
                } footer: {
                    Text("Quick Connect signs in without a password, through a Jellyfin session where you are already signed in.")
                }
            }

            CustomHeadersSection(address: serverURL, saved: { AppStorageKeys.jellyfinServerURLValue }, idPrefix: "jellyfin", draft: $headers)

            Section {
                AppSwitch("Use as music source", isOn: $enabled)
                    // Locale-independent handle for the UI-test harness.
                    .accessibilityIdentifier("jellyfin-source-toggle")
                    .onChange(of: enabled) { _, _ in saveKeepingDraft() }
            } footer: {
                Text("When on, your Jellyfin albums, artists and playlists appear in the Music tab.")
            }

            Section {
                Button {
                    signInAsking { headers.trying(at: serverURL) { testConnection() } }
                } label: {
                    Label(LocalizedStringKey(SourcePageWrite.buttonTitle(draft: hasDraft)), systemImage: "bolt.horizontal")
                }
                .disabled(isTesting || !SourceReadiness.fieldsFilled(address: serverURL, username: username))

                Button {
                    signInAsking { syncNow() }
                } label: {
                    Label("Sync Now", systemImage: "arrow.clockwise")
                }
                .disabled(isTesting || !SourceReadiness.fieldsFilled(address: serverURL, username: username))

                SourceStatusFooter(isWorking: isTesting, message: statusMessage, isError: statusIsError)
            }
        }
        .tellsSourceStatus(isWorking: isTesting, message: statusMessage)
        .navigationTitle("Jellyfin")
        .navigationBarTitleDisplayMode(.inline)
        .bottomBarClearance()
        // Leaving stores the fields of the stored account; another address
        // or user stays a draft.
        .onDisappear {
            quickConnectTask?.cancel()
            saveKeepingDraft()
        }
        // Asked again for each typed address, once typing rests.
        .task(id: serverURL) {
            do { try await JellyfinQuickConnect.restBeforeAsking() } catch { return }
            let address = SourcePageWrite.typed(serverURL)
            guard !address.isEmpty else { quickConnectOffered = false; return }
            guard let client = JellyfinProvider.quickConnectClient(address: address) else {
                quickConnectOffered = false
                return
            }
            let offered = await client.quickConnectOffered()
            guard !Task.isCancelled else { return }
            quickConnectOffered = offered
        }
        // Prefill the LAST stored state; a transiently empty
        // field must never erase a stored value.
        .onAppear {
            // A draft left on the page comes back into its fields.
            if let draft = SourceDraft.load(service: Self.draftService) {
                serverURL = draft.address
                username = draft.user
            }
            if serverURL.isEmpty { serverURL = AppStorageKeys.jellyfinServerURLValue }
            if username.isEmpty { username = AppStorageKeys.jellyfinUsernameValue }
            if password.text.isEmpty { password.fill(Self.secret.field) }
            sayNotStored()
        }
        .cleartextSignInQuestion(isPresented: $askingCleartext, address: serverURL) {
            cleartextSignIn?()
            cleartextSignIn = nil
        }
    }

    /// Signs in with a draft (stores it, and the switch of server goes with
    /// it); without one it only asks the server with what is stored.
    private func testConnection() {
        var dropped = false
        if hasDraft {
            // This sign-in is the last word: a code still shown keeps no
            // other account over it.
            quickConnectTask?.cancel()
            dropped = save(committed: true)
            SourceDraft.clear(service: Self.draftService)
        }
        if sayNotStored() { return }
        // The note under the field says what is missing.
        if password.wasLeft {
            statusMessage = nil
            ServerHeaders.finishAttempt(signedIn: false)
            return
        }
        isTesting = true
        Task {
            let answer = await SourceConnectionTest.run(
                service: .jellyfin, storedAddress: AppStorageKeys.jellyfinServerURLValue, fieldAddress: serverURL) {
                await JellyfinProvider.shared.testConnection()
            }
            setStatus(SourcePageWrite.afterSignIn(answer, dropped: dropped), isError: answer.isError)
            // The sign-in of the test stores its token.
            if !answer.isError { sayNotStored() }
            isTesting = false
        }
    }

    private func syncNow() {
        saveKeepingDraft()
        if sayNotStored() { return }
        isTesting = true
        Task {
            let err = await JellyfinProvider.shared.syncLibraryNow()
            setStatus(err ?? String(localized: "Music library synced."), isError: err != nil)
            isTesting = false
        }
    }

    /// The secret of this form and the keychain's word on it (`FormSecret`).
    private static let secret = FormSecret.jellyfin

    static let draftService = "jellyfin"

    /// Another address, user or password than the stored one stands in the
    /// fields.
    private var hasDraft: Bool {
        !SourcePageWrite.savesOnLeaving(addressField: serverURL, userField: username,
                                        passwordField: password.text,
                                        storedAddress: AppStorageKeys.jellyfinServerURLValue,
                                        storedUser: AppStorageKeys.jellyfinUsernameValue,
                                        storedPassword: Self.secret.field)
    }

    /// What leaving, a sync and the switch store: the fields only for the
    /// stored account. Another address or user is kept as a draft under its
    /// own key and stores nothing, so no switch of server happens on the way
    /// out; the switch of the page is written all the same.
    private func saveKeepingDraft() {
        if hasDraft {
            SourceDraft.save(SourceDraft.Draft(address: serverURL, user: username), service: Self.draftService)
            save(committed: false)
        } else {
            SourceDraft.clear(service: Self.draftService)
            save(committed: true)
        }
    }

    /// `committed`: the fields are stored (signing in, or the stored
    /// account); otherwise only the switch. Answers whether the stored
    /// address lost its encryption.
    @discardableResult
    private func save(committed: Bool) -> Bool {
        // Asked against the stored address, before `keep` writes the new one;
        // only stored fields can drop the encryption.
        let dropped = ServerAddressSwitch.dropsEncryption(from: AppStorageKeys.jellyfinServerURLValue, to: SourcePageWrite.typed(serverURL)) && committed
        if committed {
            let kept = Self.keep(serverURL: serverURL, username: username, password: password.text, passwordTyped: password.isTyped)
            password.settle(kept, stored: Self.secret.field, saysWhy: !dropped)
        }
        // Only a switch the person moved on this page is written: one that
        // came from the other device meanwhile stays.
        if let write = SourcePageWrite.switchToWrite(readAtOpen: enabledAtOpen, onPage: enabled) {
            AppStorageKeys.setMusicServerEnabled(write, key: AppStorageKeys.jellyfinEnabled)
            enabledAtOpen = write
        }
        JellyfinProvider.shared.reloadConfig()
        if dropped { setStatus(ErrorSentence.encryptionDropped, isError: true) }
        return dropped
    }

    /// The one way an account is stored, from the fields and from Quick
    /// Connect. Empty fields leave the stored values alone; clearing a
    /// source is done via the toggle, not by emptying a field. Answers the
    /// password that stays.
    @discardableResult
    static func keep(serverURL: String, username: String, password: String, passwordTyped: Bool = false) -> String {
        let trimmedURL = SourcePageWrite.typed(serverURL)
        // Another user is another account: its access and what the
        // stored account wrote go the way of another address.
        let typedUser = SourcePageWrite.typed(username)
        let newUser = typedUser.isEmpty ? AppStorageKeys.jellyfinUsernameValue : typedUser
        // Asked with the stored address when the field is empty: another
        // user at the stored server is another account too. The access the
        // stored account was handed out, and its password, go to no other.
        let address = trimmedURL.isEmpty ? AppStorageKeys.jellyfinServerURLValue : trimmedURL
        var password = password
        password = JellyfinProvider.passwordAfterAddress(address, user: newUser, typed: password, isTyped: passwordTyped)
        guard !Self.secret.outlives(from: AppStorageKeys.jellyfinServerURLValue, fromUser: AppStorageKeys.jellyfinUsernameValue,
                                    to: address, toUser: newUser) else {
            Logger.music.error("JELLYFIN account not stored: the keychain keeps the access of the one before")
            return password
        }
        // The same server, no longer encrypted: its token stays behind.
        JellyfinProvider.forgetAccessOnDrop(to: address)
        JellyfinProvider.forgetAccessOnSwitch(to: address, user: newUser)
        if !trimmedURL.isEmpty { AppStorageKeys.jellyfinServerURLValue = trimmedURL }
        JellyfinProvider.followNamedMove()
        let trimmedUser = typedUser
        if !trimmedUser.isEmpty {
            AppStorageKeys.jellyfinUsernameValue = trimmedUser
        }
        // The form says a password the keychain did not take: `sayNotStored`
        // reads the failed key after the save.
        if !password.isEmpty {
            if !AppStorageKeys.setJellyfinPassword(password) {
                Logger.music.error("JELLYFIN password not kept by the keychain")
            }
        }
        return password
    }

    /// One Quick Connect sign-in at a time: a second one, tapped before the
    /// first had its code, left the first running with nothing to cancel it.
    nonisolated static func startsQuickConnect(running: Bool, isTesting: Bool) -> Bool { !running && !isTesting }

    /// Shows a code and waits for its approval; the page keeps the account
    /// once it is approved. A cancel says nothing.
    private func startQuickConnect() {
        guard Self.startsQuickConnect(running: quickConnectTask != nil, isTesting: isTesting) else { return }
        let address = SourcePageWrite.typed(serverURL)
        // Not offered while the device id reads nowhere (the offer asks the
        // same client), so nothing is said here.
        guard let client = JellyfinProvider.quickConnectClient(address: address) else { return }
        statusMessage = nil
        quickConnectTask = Task {
            defer {
                quickConnectCode = nil
                quickConnectTask = nil
                // Refused or cancelled, nothing of its headers stays.
                ServerHeaders.finishAttempt(signedIn: false)
            }
            let start: (secret: Secret, code: String)
            do {
                start = try await client.quickConnectStart()
            } catch {
                guard !Task.isCancelled else { return }
                setStatus(ErrorSentence.of(error), isError: true)
                return
            }
            quickConnectCode = start.code
            let outcome = await JellyfinQuickConnect.run(
                look: { await client.quickConnectAnswer(secret: start.secret) },
                finish: {
                    await JellyfinProvider.finishQuickConnect(client: client, secret: start.secret) { user in
                        Self.keep(serverURL: address, username: user, password: "")
                    }
                },
                wait: { try await JellyfinQuickConnect.waitBetweenLooks() })
            if outcome == .signedIn {
                ServerHeaders.finishAttempt(signedIn: true)
                // Signed in at the typed address: no draft is left.
                SourceDraft.clear(service: Self.draftService)
                username = AppStorageKeys.jellyfinUsernameValue
                password.fill("")
                KnownServers.remember(address, service: .jellyfin)
                // The token of Quick Connect may not have been kept either.
                if !sayNotStored() { setStatus(String(localized: "Connected."), isError: false) }
            } else if let sentence = outcome.sentence {
                setStatus(sentence, isError: true)
            }
        }
    }

    private func setStatus(_ message: String, isError: Bool) {
        statusMessage = message
        statusIsError = isError
    }

    /// Says the sentence of a password or token the keychain did not take,
    /// after a save, after a sign-in and when the form opens; true when it
    /// said it, and then a button does not go on to the server.
    @discardableResult
    private func sayNotStored() -> Bool {
        guard let sentence = Self.secret.notStoredSentence else { return false }
        setStatus(sentence, isError: true)
        return true
    }
}
