// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import SwiftUI

/// Configure a Subsonic-compatible music server (Navidrome, Gonic, Airsonic).
/// Enter server/user/password, test the connection, switch it on. The Music tab
/// then appears in the library. Source-specific management, like the podcast and
/// gpodder source views.
struct SubsonicSourceView: View {
    @State private var serverURL = AppStorageKeys.subsonicServerURLValue
    @State private var username = AppStorageKeys.subsonicUsernameValue
    @State private var password = Self.storedPassword()
    @State private var enabled = AppStorageKeys.subsonicEnabledValue
    /// The switch as the page read it: only a change on the page is written.
    @State private var enabledAtOpen = AppStorageKeys.subsonicEnabledValue
    @State private var servesMusic = AppStorageKeys.subsonicModes.servesMusic
    @State private var servesAudiobooks = AppStorageKeys.subsonicModes.servesAudiobooks
    @State private var libraries = AppStorageKeys.subsonicKnownLibraries
    @State private var assignment = AppStorageKeys.subsonicAssignment
    private var modes: SourceModes {
        SourceModes(servesMusic: servesMusic, servesAudiobooks: servesAudiobooks)
    }
    /// Enough to build a client with. Without it the reload button would
    /// promise a round trip that cannot happen.
    private var canReachServer: Bool {
        !serverURL.trimmingCharacters(in: .whitespaces).isEmpty
            && !username.trimmingCharacters(in: .whitespaces).isEmpty
    }
    private var libraryReload: (() async -> Void)? {
        guard canReachServer else { return nil }
        return { await loadLibraries() }
    }
    @State private var isTesting = false
    /// The person's own API key, and the key as the page read it: an
    /// emptied field forgets the stored key, a field the keychain could not
    /// fill does not.
    @State private var apiKey = Self.storedApiKey()
    @State private var apiKeyAtOpen = Self.storedApiKey()
    /// Which of the two secret fields stands on the page. Only one at a
    /// time: with two secret fields below a user name, iOS laid its strong
    /// password panel over the first instead of the keyboard. The choice
    /// only shows; what travels follows the filled fields as before.
    @State private var signInChoice = Self.initialChoice(storedKey: Self.storedApiKey())
    @State private var statusMessage: String?
    @State private var statusIsError = false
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
                                          id: "subsonic-url",
                                          service: .subsonic,
                                          asksBeforeCleartext: true)
                // Another address stays a draft until the person signs in.
                if SourcePageWrite.isDraft(field: serverURL, stored: AppStorageKeys.subsonicServerURLValue) {
                    Text("Not saved yet.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("subsonic-draft-note")
                }
                CredentialField.username("Username", text: $username,
                                         id: "subsonic-username")
                Picker("Sign in with", selection: $signInChoice) {
                    Text("Password").tag(SignInChoice.password)
                    Text("API key").tag(SignInChoice.key)
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("subsonic-signin-choice")
                // The other field keeps its value while it is not shown.
                if signInChoice == .password {
                    CredentialField.secret("Password", text: $password,
                                           id: "subsonic-password")
                } else {
                    // Filled and offered by the server over https, the key
                    // alone signs in, never the password.
                    CredentialField.secret("API key", text: $apiKey,
                                           id: "subsonic-api-key", kind: .key)
                }
                // Without an offer of the server the sign-in falls back to
                // the password, which is typed under the other choice.
                if Self.fallbackNoteShown(choice: signInChoice, passwordEmpty: password.isEmpty) {
                    Text("If the server offers no key, Mär needs the password.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("subsonic-key-fallback")
                }
            } header: {
                Text("Subsonic Server")
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Works with Navidrome, Gonic and Airsonic. Example: https://music.example.com")
                    Text("Optional. With a key from your server's settings, Mär signs in with it alone and never sends the password. Navidrome 0.65 and newer offers it.")
                    CleartextHint(address: serverURL)
                }
            }

            // The key is the person's own field: never switched on here,
            // and never the password. One line says what it does here.
            if let note = Self.keyNote(address: serverURL, keyFilled: !apiKey.isEmpty) {
                Section {
                    Text(Self.sentence(of: note))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier(Self.identifier(of: note))
                }
            }

            CustomHeadersSection(address: serverURL, idPrefix: "subsonic")

            Section {
                // What can do several things may do them AT ONCE. One server,
                // one setup. Hence one switch per capability instead of an
                // either-or choice.
                AppSwitch(isOn: $servesMusic) {
                    Label("Music", systemImage: "music.note")
                }
                .accessibilityIdentifier("subsonic-serves-music")
                .onChange(of: servesMusic) { _, _ in
                    save(committed: false)
                    loadLibrariesIfAssignmentBecameNecessary()
                }
                AppSwitch(isOn: $servesAudiobooks) {
                    Label("Audiobooks", systemImage: "books.vertical")
                }
                .accessibilityIdentifier("subsonic-serves-audiobooks")
                .onChange(of: servesAudiobooks) { _, _ in
                    save(committed: false)
                    loadLibrariesIfAssignmentBecameNecessary()
                }
                if modes.isEmpty {
                    // Says it, instead of looking like a defect: nothing
                    // selected means this server feeds nothing. The
                    // credentials stay, the source simply rests.
                    Label("Nothing selected. This server currently feeds no tab. Its login stays saved.",
                          systemImage: "moon.zzz")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("subsonic-modes-empty")
                }
            } header: {
                Text("This source contains")
            } footer: {
                Text("Booksonic libraries serve audiobooks: albums appear as books in the Audiobooks tab, tracks become chapters. Never guessed: you set it here.")
            }

            // With two modes on, what each one is fed from has
            // to be said before either becomes a tab.
            SourceLibraryAssignmentSection(
                modes: modes,
                libraries: libraries,
                assignment: $assignment,
                reload: libraryReload)

            Section {
                // The tab is the USER's master (settings →
                // Libraries); this switch governs the SOURCE. Its old label
                // ("Show Music tab") promised tab behaviour it no longer has.
                AppSwitch("Music server (Subsonic)", isOn: $enabled)
                    // Locale-independent handle for the UI-test harness.
                    .accessibilityIdentifier("music-tab-toggle")
                    // The toggle acts IMMEDIATELY (like the ABS podcast
                    // toggle). Save rebuilds the client and notifies the tab
                    // bar; before, nothing happened until the view closed.
                    .onChange(of: enabled) { _, _ in save(committed: false) }
            } footer: {
                Text("When on, your albums, artists and playlists appear in a Music tab in the library.")
            }

            // The metadata feature toggles moved to the MUSIC pill in
            // Settings (provider-wide, not source access). See musicSection.
            Section {
                Button {
                    signInAsking { testConnection() }
                } label: {
                    Label(LocalizedStringKey(SourcePageWrite.buttonTitle(draft: hasDraft)), systemImage: "bolt.horizontal")
                }
                .disabled(isTesting || !SourceReadiness.fieldsFilled(address: serverURL, username: username))
                .accessibilityIdentifier("subsonic-test-connection")

                // The library refresh as a VISIBLE sync (parity with the
                // other sources). Lands in Settings → Sync → Sync History.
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
                        // The outcome as a handle, for the server journeys; the colour alone is no handle.
                        .accessibilityIdentifier(statusIsError ? "subsonic-status-error" : "subsonic-status-ok")
                    LocalNetworkSettingsButton(message: statusMessage)
                }
            }
        }
        .navigationTitle("Music Server")
        .navigationBarTitleDisplayMode(.inline)
        .bottomBarClearance()
        // Leaving stores the fields of the stored account; another address
        // or user stays a draft.
        .onDisappear { saveKeepingDraft() }
        // The mask always prefills the LAST stored state. A kicked-out
        // session costs at most the password re-entry. Also refills fields the
        // early @State init may have read empty.
        .onAppear {
            // A draft left on the page comes back into its fields.
            if let draft = SourceDraft.load(service: Self.draftService) {
                serverURL = draft.address
                username = draft.user
            }
            if serverURL.isEmpty { serverURL = AppStorageKeys.subsonicServerURLValue }
            if username.isEmpty { username = AppStorageKeys.subsonicUsernameValue }
            if password.isEmpty { password = Self.storedPassword() }
            if apiKey.isEmpty {
                apiKey = Self.storedApiKey()
                apiKeyAtOpen = apiKey
                // A key the early read missed opens the page on the key too.
                signInChoice = Self.initialChoice(storedKey: apiKey)
            }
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
            var err = await LookupOccasion.deliberate { await SubsonicProvider.shared.testConnection() }
            // Only a WORKING address is remembered: the stored
            // one the test asked, not what the field holds now.
            if err == nil { KnownServers.remember(AppStorageKeys.subsonicServerURLValue, service: .subsonic) }
            if let failure = err { err = await AccessGuard.sentence(after: failure, address: serverURL) }
            setStatus(err ?? String(localized: "Connected."), isError: err != nil)
            isTesting = false
        }
    }

    /// The library refresh as a VISIBLE sync (parity with the other
    /// sources). Lands in Settings → Sync → Sync History.
    private func syncNow() {
        saveKeepingDraft()
        if sayNotStored() { return }
        isTesting = true
        Task {
            let err = await SubsonicProvider.shared.syncLibraryNow()
            setStatus(err ?? String(localized: "Music library synced."), isError: err != nil)
            isTesting = false
        }
    }

    /// The stored password into the field the person edits: a secure field
    /// edits a string. The one place the view takes the secret out.
    private static func storedPassword() -> String {
        AppStorageKeys.subsonicStoredPassword?.reveal() ?? ""
    }

    /// The key a typed address keeps its sign-in under, by the client's rule.
    private static func signInServer(_ address: String) -> String? {
        SubsonicProvider.serverAddress(address.trimmingCharacters(in: .whitespaces)).map(SubsonicClient.serverKey(for:))
    }

    /// Whether the key may travel to a typed address, by the client's check.
    private static func keyMayTravel(_ address: String) -> Bool {
        SubsonicProvider.serverAddress(address.trimmingCharacters(in: .whitespaces)).map(SubsonicSignIn.keyTransportIsSafe) ?? false
    }

    /// Whether the server offered the key or it is chosen at this address,
    /// whatever the transport.
    private static func keyInPlay(_ server: String) -> Bool {
        SubsonicClient.keyOffered(server: server) || SubsonicClient.negotiatedSignIn(server: server) == .apiKey
    }

    /// The line under the key field for this address, by `SubsonicKeyNote`.
    static func keyNote(address: String, keyFilled: Bool) -> SubsonicKeyNote? {
        guard let server = signInServer(address) else { return nil }
        return SubsonicKeyNote.below(keyFilled: keyFilled, keyMayTravel: keyMayTravel(address),
                                     offered: SubsonicClient.keyOffered(server: server),
                                     offerKnown: SubsonicClient.keyOfferKnown(server: server),
                                     keyInPlay: keyInPlay(server),
                                     signedInWithKey: SubsonicClient.negotiatedSignIn(server: server) == .apiKey)
    }

    static func sentence(of note: SubsonicKeyNote) -> String {
        switch note {
        case .offered: SubsonicClient.SubsonicError.keySignInOffered.errorDescription ?? ""
        case .needsEncryption: SubsonicClient.SubsonicError.keySignInNeedsEncryption.errorDescription ?? ""
        case .signedInWithKey: String(localized: "Signed in with the API key. The password is not sent.")
        case .notOffered: String(localized: "This server does not offer sign-in with an API key. Mär signs in with the password.")
        }
    }

    static func identifier(of note: SubsonicKeyNote) -> String {
        switch note {
        case .offered: "subsonic-key-offered"
        case .needsEncryption: "subsonic-key-needs-https"
        case .signedInWithKey: "subsonic-key-signed-in"
        case .notOffered: "subsonic-key-not-offered"
        }
    }

    /// The secret field on the page: the password or the API key.
    nonisolated enum SignInChoice: Hashable, Sendable { case password, key }

    /// The page opens on the key when one is stored, so a person who signs
    /// in with a key sees it; otherwise on the password.
    nonisolated static func initialChoice(storedKey: String) -> SignInChoice {
        storedKey.isEmpty ? .password : .key
    }

    /// The sentence that the fallback needs the password stands under the
    /// key while no password is typed: a server without an offer of key
    /// sign-in takes the password (`SubsonicSignIn`), and under the key
    /// the password field is not on the page.
    nonisolated static func fallbackNoteShown(choice: SignInChoice, passwordEmpty: Bool) -> Bool {
        choice == .key && passwordEmpty
    }

    /// Whether the form says the server's offer of key sign-in: offered,
    /// the key may travel there, and the person's key field is still empty.
    static func keyOfferShown(address: String, keyFilled: Bool) -> Bool {
        keyNote(address: address, keyFilled: keyFilled) == .offered
    }

    /// Whether the form says that the key needs an encrypted address: a key
    /// is in play (the field filled, offered, or chosen before the field),
    /// but the address is plain. Over http the wire takes the token.
    static func keyNeedsEncryptionShown(address: String, keyFilled: Bool = false) -> Bool {
        keyNote(address: address, keyFilled: keyFilled) == .needsEncryption
    }

    /// The key sign-in chosen at this address before the own key field,
    /// when the key was the password; the step of the update reads it.
    static func keySignInChosen(address: String) -> Bool {
        signInServer(address).flatMap(SubsonicClient.negotiatedSignIn(server:)) == .apiKey
    }

    /// The stored key into the field the person edits.
    private static func storedApiKey() -> String {
        AppStorageKeys.subsonicStoredApiKey?.reveal() ?? ""
    }

    /// The address part of saving the form, from the fields as typed: the
    /// rules of a switch and of a dropped encryption are asked before the
    /// address is written. Gives the password and the API key the fields
    /// keep and whether the encryption was dropped. Its own step so a
    /// witness walks the form's one way without the view's state.
    static func storeAddress(serverURL: String, username: String, password: String,
                             apiKey: String = "") -> (password: String, apiKey: String, dropped: Bool) {
        // A transiently EMPTY field must never erase the stored value. An
        // unconditional save on disappear would clear the server URL, and
        // the Music tab reacts to that live and drops on the spot.
        // Same decision as the password below: clearing a source is done via
        // the toggle, not by emptying a field.
        let trimmedURL = serverURL.trimmingCharacters(in: .whitespaces)
        // Another user is another account: its access and what the
        // stored account wrote go the way of another address.
        let typedUser = username.trimmingCharacters(in: .whitespaces)
        let newUser = typedUser.isEmpty ? AppStorageKeys.subsonicUsernameValue : typedUser
        // Asked with the stored address when the field is empty: another
        // user at the stored server is another account too. The password
        // of the stored account stays with it, also the one the field was
        // filled with.
        let address = trimmedURL.isEmpty ? AppStorageKeys.subsonicServerURLValue : trimmedURL
        let dropped = ServerAddressSwitch.dropsEncryption(from: AppStorageKeys.subsonicServerURLValue, to: serverURL.trimmingCharacters(in: .whitespaces))
        // The same server, no longer encrypted: its key choice stays behind.
        SubsonicProvider.forgetKeyChoiceOnDrop(to: address)
        // The key goes the way of the password, by the same rule.
        let apiKey = SubsonicProvider.apiKeyAfterAddress(address, user: newUser, typed: apiKey)
        var password = password
        password = SubsonicProvider.passwordAfterAddress(address, user: newUser, typed: password)
        SubsonicProvider.forgetAccessOnSwitch(to: address, user: newUser)
        if !trimmedURL.isEmpty { AppStorageKeys.subsonicServerURLValue = trimmedURL }
        return (password, apiKey, dropped)
    }

    static let draftService = "subsonic"

    /// Another address or user than the stored one stands in the fields.
    private var hasDraft: Bool {
        !SourcePageWrite.savesOnLeaving(addressField: serverURL, userField: username,
                                        storedAddress: AppStorageKeys.subsonicServerURLValue,
                                        storedUser: AppStorageKeys.subsonicUsernameValue)
    }

    /// What leaving, a sync and the libraries store: the fields only for
    /// the stored account. Another address or user is kept as a draft under
    /// its own key and stores nothing, so no switch of server happens on the
    /// way out; the switches of the page are written all the same.
    private func saveKeepingDraft() {
        if hasDraft {
            SourceDraft.save(SourceDraft.Draft(address: serverURL, user: username), service: Self.draftService)
            save(committed: false)
        } else {
            SourceDraft.clear(service: Self.draftService)
            save(committed: true)
        }
    }

    /// `committed`: the person is done with the fields (signing in, or the
    /// stored account on leaving, a sync, the libraries). A switch moved while an address is half
    /// typed stores no address, user or password: asked with the half typed
    /// field, the rule of a switch forgot the password and the rows.
    private func save(committed: Bool) {
        var dropped = false
        if committed {
            // An empty field reaches the address step as empty: it keeps
            // the stored address, as before.
            let field = SourcePageWrite.addressToStore(field: serverURL, committed: committed) ?? ""
            let stored = Self.storeAddress(serverURL: field, username: username, password: password, apiKey: apiKey)
            password = stored.password
            apiKey = stored.apiKey
            dropped = stored.dropped
            let trimmedUser = username.trimmingCharacters(in: .whitespaces)
            if !trimmedUser.isEmpty {
                AppStorageKeys.subsonicUsernameValue = trimmedUser
            }
            // NEVER persist an empty field as a keychain DELETE. When the
            // @State init read the password as empty (locked-device keychain
            // failure), the unconditional save on disappear silently erased the
            // stored credential. An empty field simply leaves the keychain alone.
            if !password.isEmpty {
                if !AppStorageKeys.setSubsonicPassword(password) { sayNotStored() }
            }
            // The key: kept when filled; forgotten only when the person
            // emptied a field that held one, never for a field the keychain
            // could not fill.
            if !apiKey.isEmpty {
                if !AppStorageKeys.setSubsonicApiKey(apiKey) { sayNotStored() }
            } else if !apiKeyAtOpen.isEmpty {
                AppStorageKeys.setSubsonicApiKey("")
            }
            apiKeyAtOpen = apiKey
        }
        // Only a switch the person moved on this page is written: one that
        // came from the other device meanwhile stays.
        if let write = SourcePageWrite.switchToWrite(readAtOpen: enabledAtOpen, onPage: enabled) {
            AppStorageKeys.subsonicEnabledValue = write
            enabledAtOpen = write
        }
        AppStorageKeys.subsonicModes = modes
        AppStorageKeys.subsonicAssignment = assignment
        // Rebuild the client so the next request uses the new credentials.
        // Via the session so BOTH music clients and the tab bar reconfigure.
        AppSession.shared.reconfigureSources()
        if dropped { setStatus(ErrorSentence.encryptionDropped, isError: true) }
    }

    /// Fetch the server's libraries. The client is built from the STORED
    /// credentials: a new password of the stored account is stored first,
    /// another address stays a draft and the stored server is asked.
    private func loadLibraries() async {
        saveKeepingDraft()
        let before = assignment
        // A failure keeps the list shown and says so in the status line,
        // like the test and the sync.
        switch await FetchAnswer.of("subsonic libraries", logger: .music, { try await SubsonicProvider.shared.refreshLibraries() }) {
        case .value(let fetched):
            libraries = fetched
        case .failed:
            setStatus(String(localized: "The library could not be reached. Check the server and try again."), isError: true)
        case .cancelled:
            break
        }
        // Pruning may have dropped assignments for libraries that are gone.
        // A choice made on the page during the load wins: it is written,
        // and the next load prunes it.
        let pruned = AppStorageKeys.subsonicAssignment
        if assignment == before {
            assignment = pruned
        } else {
            AppStorageKeys.subsonicAssignment = assignment
        }
    }

    /// A second mode without a library list would show nothing but a question.
    /// Asking the server the moment the question arises is the difference
    /// between a screen that works and one that waits to be poked.
    private func loadLibrariesIfAssignmentBecameNecessary() {
        guard modes.needsLibraryAssignment, libraries.isEmpty, canReachServer else { return }
        Task { await loadLibraries() }
    }

    private func setStatus(_ message: String, isError: Bool) {
        statusMessage = message
        statusIsError = isError
    }

    /// Says the sentence of a password the keychain did not take, after a
    /// save and when the form opens; true when it said it, and then a
    /// button does not go on to the server with no password.
    @discardableResult
    private func sayNotStored() -> Bool {
        guard let sentence = KeychainStore.notStoredSentence(forKeys: [KeychainKey.subsonicPassword]) else { return false }
        setStatus(sentence, isError: true)
        return true
    }
}
