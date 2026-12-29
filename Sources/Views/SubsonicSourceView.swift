// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import OSLog
import SwiftUI

/// Configure a Subsonic-compatible music server (Navidrome, Gonic, Airsonic).
/// Enter server/user/password, test the connection, switch it on. The Music tab
/// then appears in the library. Source-specific management, like the podcast and
/// gpodder source views.
struct SubsonicSourceView: View {
    @State private var serverURL = AppStorageKeys.subsonicServerURLValue
    @State private var username = AppStorageKeys.subsonicUsernameValue
    @State private var password = SecretField(Self.secret.field)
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
        !SourcePageWrite.typed(serverURL).isEmpty
            && !SourcePageWrite.typed(username).isEmpty
    }
    private var libraryReload: (() async -> Void)? {
        guard canReachServer else { return nil }
        return { await loadLibraries() }
    }
    @State private var isTesting = false
    /// The person's own API key, and the key as the page read it: an
    /// emptied field forgets the stored key, a field the keychain could not
    /// fill does not.
    @State private var apiKey = SecretField(Self.storedApiKey())
    @State private var apiKeyAtOpen = Self.storedApiKey()
    /// Which of the two secret fields stands on the page. Only one at a
    /// time: with two secret fields below a user name, iOS laid its strong
    /// password panel over the first instead of the keyboard. The choice
    /// only shows; what travels follows the filled fields as before.
    @State private var signInChoice = Self.initialChoice(storedKey: Self.storedApiKey())
    @State private var statusMessage: String?
    @State private var statusIsError = false
    /// The question before a sign-in at a public http address, and the
    /// action it holds until "Sign In Anyway".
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
                                          id: "subsonic-url",
                                          service: .subsonic,
                                          asksBeforeCleartext: true)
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
                    CredentialField.secret("Password", text: $password.typing,
                                           id: "subsonic-password")
                } else {
                    // Filled and offered by the server over https, the key
                    // alone signs in, never the password.
                    CredentialField.secret("API key", text: $apiKey.typing,
                                           id: "subsonic-api-key", kind: .key)
                }
                if password.wasLeft || apiKey.wasLeft {
                    Text(SecretField.leftSentence)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("subsonic-secret-left")
                }
                // Without an offer of the server the sign-in falls back to
                // the password, which is typed under the other choice.
                if Self.fallbackNoteShown(choice: signInChoice, passwordEmpty: password.text.isEmpty) {
                    Text("If the server offers no key, Mär needs the password.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("subsonic-key-fallback")
                }
                // Another address, user, password or key stays a draft until
                // the person signs in; below the fields, since it may be any.
                if hasDraft {
                    Text("Not saved yet.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("subsonic-draft-note")
                } else if statusMessage == nil {
                    ServerMovedLine(servers: [AppStorageKeys.subsonicServerURLValue])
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
            if let note = Self.keyNote(address: serverURL, keyFilled: !apiKey.text.isEmpty) {
                Section {
                    Text(Self.sentence(of: note))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier(Self.identifier(of: note))
                }
            }

            CustomHeadersSection(address: serverURL, saved: { AppStorageKeys.subsonicServerURLValue }, idPrefix: "subsonic", draft: $headers)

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
                    signInAsking { headers.trying(at: serverURL) { testConnection() } }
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

                SourceStatusFooter(isWorking: isTesting, message: statusMessage, isError: statusIsError,
                                   accessibilityPrefix: "subsonic")
            }
        }
        .tellsSourceStatus(isWorking: isTesting, message: statusMessage)
        .navigationTitle("Music Server")
        .navigationBarTitleDisplayMode(.inline)
        .bottomBarClearance()
        // A library's tab acts at once, like the switch, and does not wait
        // for the page to close.
        .onChange(of: assignment) {
            if AppStorageKeys.subsonicAssignment != assignment { save(committed: false) }
        }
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
            if password.text.isEmpty { password.fill(Self.secret.field) }
            if apiKey.text.isEmpty {
                apiKey.fill(Self.storedApiKey())
                apiKeyAtOpen = apiKey.text
                // A key the early read missed opens the page on the key too.
                signInChoice = Self.initialChoice(storedKey: apiKey.text)
            }
            sayNotStored()
        }
        .cleartextSignInQuestion(isPresented: $askingCleartext, address: serverURL) {
            cleartextSignIn?()
            cleartextSignIn = nil
        }
    }

    /// Whether the button stores the fields before it asks the server: a
    /// draft, and an emptied key field, or the check still signs in with the
    /// key the person took out.
    nonisolated static func storesBeforeAsking(hasDraft: Bool, apiKey: String, apiKeyAtOpen: String) -> Bool {
        hasDraft || (apiKey.isEmpty && !apiKeyAtOpen.isEmpty)
    }

    /// Signs in with a draft (stores it, and the switch of server goes with
    /// it); without one it only asks the server with what is stored.
    private func testConnection() {
        var dropped = false
        if Self.storesBeforeAsking(hasDraft: hasDraft, apiKey: apiKey.text, apiKeyAtOpen: apiKeyAtOpen) {
            dropped = save(committed: true)
            SourceDraft.clear(service: Self.draftService)
        }
        if sayNotStored() { return }
        // The note under the field says what is missing.
        if password.wasLeft || apiKey.wasLeft, password.text.isEmpty, apiKey.text.isEmpty {
            statusMessage = nil
            ServerHeaders.finishAttempt(signedIn: false)
            return
        }
        isTesting = true
        Task {
            let answer = await SourceConnectionTest.run(
                service: .subsonic, storedAddress: AppStorageKeys.subsonicServerURLValue, fieldAddress: serverURL) {
                await SubsonicProvider.shared.testConnection()
            }
            setStatus(SourcePageWrite.afterSignIn(answer, dropped: dropped), isError: answer.isError)
            isTesting = false
            // A new account has libraries of its own to assign.
            if !answer.isError { loadLibrariesIfAssignmentBecameNecessary() }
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

    /// The secret of this form and the keychain's word on it (`FormSecret`).
    private static let secret = FormSecret.subsonic

    /// The key a typed address keeps its sign-in under, by the client's rule.
    private static func signInServer(_ address: String) -> String? {
        SubsonicProvider.serverAddress(SourcePageWrite.typed(address)).map(SubsonicClient.serverKey(for:))
    }

    /// Whether the key may travel to a typed address, by the client's check.
    private static func keyMayTravel(_ address: String) -> Bool {
        SubsonicProvider.serverAddress(SourcePageWrite.typed(address)).map(SubsonicSignIn.keyTransportIsSafe) ?? false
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

    /// The stored key into the field the person edits.
    private static func storedApiKey() -> String {
        AppStorageKeys.subsonicStoredApiKey?.reveal() ?? ""
    }

    /// The address part of saving the form, from the fields as typed: the
    /// rules of a switch and of a dropped encryption are asked before the
    /// address is written. Gives the password and the API key the fields
    /// keep and whether the encryption was dropped; `refused`: the keychain
    /// keeps the access of the account before, so nothing was stored. Its
    /// own step so a witness walks the form's one way without the view's
    /// state.
    static func storeAddress(serverURL: String, username: String, password: String, passwordTyped: Bool = false,
                             apiKey: String = "", apiKeyTyped: Bool = false) -> (password: String, apiKey: String, dropped: Bool, refused: Bool) {
        // A transiently EMPTY field must never erase the stored value. An
        // unconditional save on disappear would clear the server URL, and
        // the Music tab reacts to that live and drops on the spot.
        // Same decision as the password below: clearing a source is done via
        // the toggle, not by emptying a field.
        let trimmedURL = SourcePageWrite.typed(serverURL)
        // Another user is another account: its access and what the
        // stored account wrote go the way of another address.
        let typedUser = SourcePageWrite.typed(username)
        let newUser = typedUser.isEmpty ? AppStorageKeys.subsonicUsernameValue : typedUser
        // Asked with the stored address when the field is empty: another
        // user at the stored server is another account too. The password
        // of the stored account stays with it, also the one the field was
        // filled with.
        let address = trimmedURL.isEmpty ? AppStorageKeys.subsonicServerURLValue : trimmedURL
        let dropped = ServerAddressSwitch.dropsEncryption(from: AppStorageKeys.subsonicServerURLValue, to: SourcePageWrite.typed(serverURL))
        // The key goes the way of the password, by the same rule.
        let apiKey = SubsonicProvider.apiKeyAfterAddress(address, user: newUser, typed: apiKey, isTyped: apiKeyTyped)
        var password = password
        password = SubsonicProvider.passwordAfterAddress(address, user: newUser, typed: password, isTyped: passwordTyped)
        guard !Self.secret.outlives(from: AppStorageKeys.subsonicServerURLValue, fromUser: AppStorageKeys.subsonicUsernameValue,
                                    to: address, toUser: newUser) else {
            Logger.music.error("SUBSONIC account not stored: the keychain keeps the access of the one before")
            return (password, apiKey, false, true)
        }
        // The same server, no longer encrypted: its key choice stays behind.
        SubsonicProvider.forgetKeyChoiceOnDrop(to: address)
        SubsonicProvider.forgetAccessOnSwitch(to: address, user: newUser)
        if !trimmedURL.isEmpty { AppStorageKeys.subsonicServerURLValue = trimmedURL }
        SubsonicProvider.followNamedMove()
        return (password, apiKey, dropped, false)
    }

    static let draftService = "subsonic"

    /// Another address, user, password or API key than the stored one
    /// stands in the fields.
    private var hasDraft: Bool {
        !SourcePageWrite.savesOnLeaving(addressField: serverURL, userField: username,
                                        passwordField: password.text, keyField: apiKey.text,
                                        storedAddress: AppStorageKeys.subsonicServerURLValue,
                                        storedUser: AppStorageKeys.subsonicUsernameValue,
                                        storedPassword: Self.secret.field, storedKey: apiKeyAtOpen)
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
    /// Answers whether the stored address lost its encryption.
    @discardableResult
    private func save(committed: Bool) -> Bool {
        var dropped = false
        if committed {
            // An empty field reaches the address step as empty: it keeps
            // the stored address, as before.
            let field = SourcePageWrite.addressToStore(field: serverURL, committed: committed) ?? ""
            let account = MusicAccountSwitch.generation
            let stored = Self.storeAddress(serverURL: field, username: username, password: password.text, passwordTyped: password.isTyped,
                                           apiKey: apiKey.text, apiKeyTyped: apiKey.isTyped)
            // The stored address stands without a sign-in typed into it; the
            // field follows, or it would read as a draft.
            if !stored.refused, !field.isEmpty { serverURL = AppStorageKeys.subsonicServerURLValue }
            // The libraries on the page went with the account they are of.
            if MusicAccountSwitch.generation != account {
                libraries = []
                assignment = SourceLibraryAssignment()
            }
            dropped = stored.dropped
            // Once the keychain has what it takes.
            defer {
                password.settle(stored.password, stored: Self.secret.field, saysWhy: !dropped)
                apiKey.settle(stored.apiKey, stored: Self.storedApiKey(), saysWhy: !dropped)
            }
            guard !stored.refused else {
                sayNotStored()
                return false
            }
            let trimmedUser = SourcePageWrite.typed(username)
            if !trimmedUser.isEmpty {
                AppStorageKeys.subsonicUsernameValue = trimmedUser
            }
            // NEVER persist an empty field as a keychain DELETE. When the
            // @State init read the password as empty (locked-device keychain
            // failure), the unconditional save on disappear silently erased the
            // stored credential. An empty field simply leaves the keychain alone.
            if !stored.password.isEmpty {
                if !AppStorageKeys.setSubsonicPassword(stored.password) { sayNotStored() }
            }
            // The key: kept when filled; forgotten only when the person
            // emptied a field that held one, never for a field the keychain
            // could not fill.
            if !stored.apiKey.isEmpty {
                if !AppStorageKeys.setSubsonicApiKey(stored.apiKey) { sayNotStored() }
            } else if !apiKeyAtOpen.isEmpty {
                AppStorageKeys.setSubsonicApiKey("")
            }
            apiKeyAtOpen = stored.apiKey
        }
        // Only a switch the person moved on this page is written: one that
        // came from the other device meanwhile stays.
        if let write = SourcePageWrite.switchToWrite(readAtOpen: enabledAtOpen, onPage: enabled) {
            AppStorageKeys.setMusicServerEnabled(write, key: AppStorageKeys.subsonicEnabled)
            enabledAtOpen = write
        }
        AppStorageKeys.subsonicModes = modes
        AppStorageKeys.subsonicAssignment = assignment
        // Rebuild the client so the next request uses the new credentials.
        // Via the session so BOTH music clients and the tab bar reconfigure.
        AppSession.shared.reconfigureSources()
        if dropped { setStatus(ErrorSentence.encryptionDropped, isError: true) }
        return dropped
    }

    /// Why the libraries cannot be asked for now; nil when they can. The
    /// provider without a client answers with the stored list as if the
    /// server had said it. A page with a draft needs the sign-in first.
    static func whyNotAsked(reachable: Bool, hasDraft: Bool) -> String? {
        guard !reachable else { return nil }
        if hasDraft { return String(localized: "Sign in first, then the libraries can be loaded.") }
        let missing = SourceReadiness.missing(active: AppStorageKeys.subsonicActive,
                                              sourceEnabled: AppStorageKeys.subsonicEnabledValue,
                                              servesAnything: !AppStorageKeys.subsonicModes.isEmpty,
                                              address: AppStorageKeys.subsonicServerURLValue,
                                              username: AppStorageKeys.subsonicUsernameValue)
        return (missing ?? .address).sentence
    }

    /// The sentence of libraries that did not come, with the code; nil for
    /// every other answer.
    static func sentence<Value: Sendable>(ofLibraries answer: FetchAnswer<Value>) -> String? {
        guard case .failed(_, let code) = answer else { return nil }
        return ErrorSentence.with(String(localized: "The library could not be reached. Check the server and try again."), code: code)
    }

    /// Fetch the server's libraries. The client is built from the STORED
    /// credentials: a draft in the fields (another address, user, password
    /// or key) stays one, and the stored account is asked.
    private func loadLibraries() async {
        saveKeepingDraft()
        if sayNotStored() { return }
        let provider = SubsonicProvider.shared
        if let why = Self.whyNotAsked(reachable: provider.isAvailable, hasDraft: hasDraft) {
            return setStatus(why, isError: true)
        }
        let before = assignment
        // A failure keeps the list shown and says so in the status line,
        // like the test and the sync.
        let answer = await FetchAnswer.of("subsonic libraries", logger: .music) { try await provider.refreshLibraries() }
        if let fetched = answer.value { libraries = fetched }
        if let sentence = Self.sentence(ofLibraries: answer) { setStatus(sentence, isError: true) }
        // Pruning may have dropped assignments for libraries that are gone.
        // A choice made on the page during the load wins: it is written,
        // and the next load prunes it.
        let after = SourcePageWrite.afterLoad(before: before, onPage: assignment, stored: AppStorageKeys.subsonicAssignment)
        assignment = after.page
        if let write = after.write { AppStorageKeys.subsonicAssignment = write }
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
        guard let sentence = Self.secret.notStoredSentence else { return false }
        setStatus(sentence, isError: true)
        return true
    }
}

nonisolated extension SourcePageWrite {
    /// What a page says after its sign-in. One that failed over an address
    /// that lost its encryption (`dropped`) says first that the stored
    /// sign-in was removed: the server's refusal only follows from it.
    static func afterSignIn(_ answer: (message: String, isError: Bool), dropped: Bool) -> String {
        answer.isError && dropped ? "\(ErrorSentence.encryptionDropped) \(answer.message)" : answer.message
    }
}
