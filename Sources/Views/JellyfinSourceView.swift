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
    @State private var password = Self.storedPassword()
    @State private var enabled = AppStorageKeys.jellyfinEnabledValue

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
                // Another address stays a draft until the person signs in.
                if SourcePageWrite.isDraft(field: serverURL, stored: AppStorageKeys.jellyfinServerURLValue) {
                    Text("Not saved yet.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("jellyfin-draft-note")
                }
                CredentialField.username("Username", text: $username,
                                         id: "jellyfin-username")
                CredentialField.secret("Password", text: $password,
                                       id: "jellyfin-password")
            } header: {
                Text("Jellyfin Server")
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Example: https://jellyfin.example.com. Sign-in stores an access token in the keychain.")
                    CleartextHint(address: serverURL)
                }
            }

            if quickConnectOffered {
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
                            signInAsking { startQuickConnect() }
                        } label: {
                            Label("Sign in with Quick Connect", systemImage: "qrcode")
                        }
                        .disabled(isTesting)
                        .accessibilityIdentifier("jellyfin-quick-connect")
                    }
                } footer: {
                    Text("Quick Connect signs in without a password, through a Jellyfin session where you are already signed in.")
                }
            }

            CustomHeadersSection(address: serverURL, idPrefix: "jellyfin")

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
                    signInAsking { testConnection() }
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

                if isTesting {
                    HStack { ProgressView(); Text("Working…").foregroundStyle(.secondary) }
                }
                if let statusMessage {
                    Text(statusMessage)
                        .font(.footnote)
                        .foregroundStyle(statusIsError ? .red : .secondary)
                    LocalNetworkSettingsButton(message: statusMessage)
                }
            }
        }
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
            let address = serverURL.trimmingCharacters(in: .whitespaces)
            guard !address.isEmpty else { quickConnectOffered = false; return }
            guard let client = JellyfinProvider.quickConnectClient(address: address) else {
                quickConnectOffered = false
                return
            }
            quickConnectOffered = await client.quickConnectOffered()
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
            if password.isEmpty { password = Self.storedPassword() }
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
        if hasDraft {
            save(committed: true)
            SourceDraft.clear(service: Self.draftService)
        }
        if sayNotStored() { return }
        isTesting = true
        Task {
            // A press gets the answer of now, even during the
            // rest after a refused connection.
            var err = await LookupOccasion.deliberate { await JellyfinProvider.shared.testConnection() }
            // Only a WORKING address is remembered.
            if err == nil { KnownServers.remember(serverURL, service: .jellyfin) }
            if let failure = err { err = await AccessGuard.sentence(after: failure, address: serverURL) }
            setStatus(err ?? String(localized: "Connected."), isError: err != nil)
            // The sign-in of the test stores its token.
            if err == nil { sayNotStored() }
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

    /// The stored password into the field the person edits: a secure field
    /// edits a string. The one place the view takes the secret out.
    private static func storedPassword() -> String {
        AppStorageKeys.jellyfinStoredPassword?.reveal() ?? ""
    }

    static let draftService = "jellyfin"

    /// Another address or user than the stored one stands in the fields.
    private var hasDraft: Bool {
        !SourcePageWrite.savesOnLeaving(addressField: serverURL, userField: username,
                                        storedAddress: AppStorageKeys.jellyfinServerURLValue,
                                        storedUser: AppStorageKeys.jellyfinUsernameValue)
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
    /// account); otherwise only the switch.
    private func save(committed: Bool) {
        // Asked against the stored address, before `keep` writes the new one;
        // only stored fields can drop the encryption.
        let dropped = ServerAddressSwitch.dropsEncryption(from: AppStorageKeys.jellyfinServerURLValue, to: serverURL.trimmingCharacters(in: .whitespaces)) && committed
        if committed {
            password = Self.keep(serverURL: serverURL, username: username, password: password)
        }
        AppStorageKeys.jellyfinEnabledValue = enabled
        JellyfinProvider.shared.reloadConfig()
        if dropped { setStatus(ErrorSentence.encryptionDropped, isError: true) }
    }

    /// The one way an account is stored, from the fields and from Quick
    /// Connect. Empty fields leave the stored values alone; clearing a
    /// source is done via the toggle, not by emptying a field. Answers the
    /// password that stays.
    @discardableResult
    static func keep(serverURL: String, username: String, password: String) -> String {
        let trimmedURL = serverURL.trimmingCharacters(in: .whitespaces)
        // Another user is another account: its access and what the
        // stored account wrote go the way of another address.
        let typedUser = username.trimmingCharacters(in: .whitespaces)
        let newUser = typedUser.isEmpty ? AppStorageKeys.jellyfinUsernameValue : typedUser
        // Asked with the stored address when the field is empty: another
        // user at the stored server is another account too. The access the
        // stored account was handed out, and its password, go to no other.
        let address = trimmedURL.isEmpty ? AppStorageKeys.jellyfinServerURLValue : trimmedURL
        var password = password
        // The same server, no longer encrypted: its token stays behind.
        JellyfinProvider.forgetAccessOnDrop(to: address)
        password = JellyfinProvider.passwordAfterAddress(address, user: newUser, typed: password)
        JellyfinProvider.forgetAccessOnSwitch(to: address, user: newUser)
        if !trimmedURL.isEmpty { AppStorageKeys.jellyfinServerURLValue = trimmedURL }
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

    /// Shows a code and waits for its approval; the page keeps the account
    /// once it is approved. A cancel says nothing.
    private func startQuickConnect() {
        let address = serverURL.trimmingCharacters(in: .whitespaces)
        // Not offered while the device id reads nowhere (the offer asks the
        // same client), so nothing is said here.
        guard let client = JellyfinProvider.quickConnectClient(address: address) else { return }
        statusMessage = nil
        quickConnectTask = Task {
            defer { quickConnectCode = nil; quickConnectTask = nil }
            let start: (secret: Secret, code: String)
            do {
                start = try await client.quickConnectStart()
            } catch {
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
                // Signed in at the typed address: no draft is left.
                SourceDraft.clear(service: Self.draftService)
                username = AppStorageKeys.jellyfinUsernameValue
                password = ""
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
        let keys = [KeychainKey.jellyfinPassword, KeychainKey.jellyfinToken]
        guard let sentence = KeychainStore.notStoredSentence(forKeys: keys) else { return false }
        setStatus(sentence, isError: true)
        return true
    }
}
