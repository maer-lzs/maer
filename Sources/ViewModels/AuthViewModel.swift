// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Combine
import OSLog

@MainActor
final class AuthViewModel: ObservableObject {
    enum LoginMode: Hashable {
        case password
        case token
    }

    @Published var serverURLString: String
    @Published var loginMode: LoginMode = .password
    @Published var username: String = ""
    @Published var password: String = ""
    @Published var apiToken: String = ""
    @Published var isLoggedIn: Bool
    /// The ways of signing in that a button of the form starts.
    enum SignInWay: Sendable {
        case connect
        case singleSignOn
    }
    /// The way of signing in that runs now; nil while none runs. The button
    /// of that way shows the progress, every button waits while one runs.
    @Published private(set) var running: SignInWay?
    /// Whether the button of `way` shows the progress.
    nonisolated static func showsProgress(_ way: SignInWay, running: SignInWay?) -> Bool { running == way }
    var isLoading: Bool { running != nil }
    @Published var errorMessage: String?
    /// The session is DOUBTED, never dissolved. A homeserver coming
    /// back up answers 401 for minutes. The rule this state exists for:
    /// **credentials are deleted by the user, never by a server answer.**
    /// While suspect the app keeps the token, shows the state at the source
    /// entry and re-probes itself. On network return and periodically.
    @Published private(set) var sessionSuspect = false
    /// Set once a probe reached the server AND it still said 401: then the
    /// token really is invalid and re-signing in is offered (prefilled).
    /// Still without deleting anything behind the user's back.
    @Published private(set) var needsReauth = false
    /// The rejection came with an update of the server to a release that
    /// ended every access without an expiry (`ServerRelease`): the person
    /// signs in once more, and the sentence says why.
    @Published private(set) var serverWasUpdated = false
    /// The ways of signing in the typed server offers, with the address
    /// they were read for; nil while unread or after a failed read.
    @Published private(set) var signInMethods: (address: String, methods: ABSSignInMethods)?

    let apiClient: APIClient

    /// The server address as the source pages show it. One name for the
    /// fact, so the source page and the source map read the same thing.
    var serverAddress: String { apiClient.baseURL.absoluteString }

    /// The stored access could not be read (the device not unlocked since it
    /// started): the person is not known to be signed out, so the sign-in
    /// state stays, the client has no token and the source is not
    /// available, until `rereadIfUnknown` reads it.
    @Published private(set) var accessUnknown: Bool

    /// The sign-in succeeded, but the keychain did not take its token: it
    /// holds only until the app ends. The sentence, with its code, for the
    /// card of the session in the library; nil once a sign-in stores it.
    @Published private(set) var signInNotKept: String?

    /// The keychain read, a seam for the witness.
    private let readKeychain: (String) -> KeychainRead
    /// The address the server is set up under now; empty while none is, or
    /// while the keychain cannot be read. A sign-out leaves the address for
    /// the form, but the server is not set up any more; an access that
    /// cannot be read is no sign-out.
    var savedAddress: String {
        guard isLoggedIn || accessUnknown || readKeychain(KeychainKey.apiToken) != .missing else { return "" }
        return readKeychain(KeychainKey.serverURL).secret?.reveal() ?? ""
    }
    /// Stores the server address in the keychain and says whether it held;
    /// a seam for the witness.
    private let saveAddress: (String) -> Bool
    /// Stores the token and reads it back; a seam for the witness. Its
    /// default is the door of the token into the keychain: writes stay
    /// strings.
    private let storeToken: (Secret) -> TokenStore.Outcome
    /// Deletes a keychain entry; a seam for the witness of a delete that
    /// does not hold.
    private let deleteKey: (String) -> Void
    /// Where the renewal token of an expiring access is kept; a seam for
    /// the witness.
    private let renewalDoor: TokenRenewal.Door
    /// The queue whose stands a switch of the account holds and forgets; a
    /// witness hands in its own.
    private let syncQueue: SyncQueue
    /// Holds what a person who left heard there; none for a model without it.
    private let heldHistory: HeldHistory?
    /// Says that the sources changed, after a sign-in and a sign-out; a
    /// seam for the witness of what stands at that moment.
    private let sourcesChanged: () -> Void

    init(read: @escaping (String) -> KeychainRead = { KeychainStore.read(forKey: $0) },
         saveAddress: @escaping (String) -> Bool = { KeychainStore.save($0, forKey: KeychainKey.serverURL) },
         storeToken: @escaping (Secret) -> TokenStore.Outcome = { TokenStore.store($0.reveal()) },
         deleteKey: @escaping (String) -> Void = { KeychainStore.delete(forKey: $0) },
         renewalDoor: TokenRenewal.Door = .keychain, syncQueue: SyncQueue? = nil, heldHistory: HeldHistory? = nil,
         sourcesChanged: @escaping () -> Void = { AppSession.shared.notifySourcesChanged() }) {
        self.syncQueue = syncQueue ?? .shared
        self.heldHistory = heldHistory
        self.renewalDoor = renewalDoor
        self.sourcesChanged = sourcesChanged
        self.readKeychain = read
        self.saveAddress = saveAddress
        self.storeToken = storeToken
        self.deleteKey = deleteKey
        let (storedURL, storedToken) = ABSStoredAccess.settled(read)
        let state = SignInState.of(url: storedURL, token: storedToken)
        let storedURLString = storedURL.secret?.reveal() ?? ""

        self.serverURLString = storedURLString
        let storedAddress = Self.normalizedURL(from: storedURLString)
        let url = storedAddress ?? URL(string: ServerAddressSwitch.placeholder)!
        // A token goes only to its own host: one left without an address
        // (a sign-out whose delete did not hold) is never handed to the
        // client, so no request carries it.
        self.apiClient = Self.makeClient(baseURL: url, token: storedAddress == nil ? nil : storedToken.secret)
        if storedAddress == nil, storedToken.secret != nil {
            Logger.library.notice("AUTH token without address at start: not handed to the client")
        }
        self.isLoggedIn = state.signedIn
        self.accessUnknown = state.unknown
        apiClient.accessUnknown = state.unknown
        // The renewal token of an expiring access, beside its address only, as
        // the token, and beside an access: alone it is nobody's.
        apiClient.renewalDoor = renewalDoor
        if storedAddress == nil || storedToken == .missing {
            apiClient.updateRenewal(nil)
        } else {
            apiClient.updateRenewal(read: renewalDoor.read())
        }
        if state.unknown {
            Logger.library.notice("ABS access unreadable at start: signed in kept, read again on return")
        }
        AppStorageKeys.normalizeABSServers()
        if ABSStoredAccess.wasTakenBack, state.signedIn, let storedAddress { noteTheOneBefore(at: storedAddress.absoluteString) }
        noteStored(storedURLString, unknown: state.unknown)
        Self.sweepCookies(ofStored: storedURLString)

        // A 401 marks the session SUSPECT. It never destroys the login.
        apiClient.onUnauthorized = { [weak self] in
            guard let self, self.isLoggedIn else { return }
            self.markSessionSuspect()
        }
        apiClient.onAuthorized = { [weak self] in self?.endDoubt() }
    }

    /// What the app notes of the address it finds stored, at the start and
    /// once it reads. A device that stored a server before the server was
    /// remembered takes that address as its server, without a switch, also
    /// when it is signed out: the address stays after a sign-out.
    private func noteStored(_ address: String, unknown: Bool) {
        // Whether the notes were of a sign-in that did not stand is answered.
        if !unknown { AppStorageKeys.set(nil, for: AppStorageKeys.absSignInUnfinished) }
        guard AppStorageKeys.string(AppStorageKeys.absSignedInServer) == nil, let url = Self.normalizedURL(from: address) else { return }
        AppStorageKeys.set(ABSServerScope.identity(of: url.absoluteString), for: AppStorageKeys.absSignedInServer)
    }

    /// The access of the person before is back, and the app had already
    /// noted the next one (`ABSStoredAccess.wasTakenBack`): that one leaves
    /// as at a sign-in of somebody else, and the server is asked whose the
    /// access is (`learnUser`). Until then nothing that waits goes out.
    private func noteTheOneBefore(at address: String) {
        guard let leaving = AccountStamp.now(.audiobookshelf) else { return }
        syncQueue.nameOwn(as: leaving)
        BookmarkQueue.shared.nameOwn()
        syncQueue.leftAccounts.note(.init(id: leaving.user ?? "", name: leaving.name ?? ""), server: leaving.server, change: leaving.change,
                                    takesMarks: true, latest: syncQueue.latestStand(at: leaving.server))
        let places = HeldStands(defaults: AppStorageKeys.store)
        places.takeLastTitles(from: leaving, playing: nil)
        places.take(from: leaving, playing: nil)
        AppStorageKeys.noteABSAccountChange(at: address)
        AppStorageKeys.noteABSSignIn(address, nowMs: Date().timeIntervalSince1970 * 1000)
        AppStorageKeys.set(nil, for: AppStorageKeys.absSignedInUser)
        AppStorageKeys.set(nil, for: AppStorageKeys.absSignedInName)
        AppStorageKeys.set("", for: AppStorageKeys.absUserByServer)
        AppStorageKeys.set(true, for: AppStorageKeys.absUserUnanswered)
        StandPerson.opens()
        Logger.library.notice("AUTH the notes were of a sign-in that did not stand: the server is asked who is signed in")
        // Later: the session this model belongs to may still be built.
        Task { [heldHistory] in heldHistory?.layDown(for: leaving) }
        Task { [weak self] in
            await self?.forgetWhatTheServerNamed()
            await self?.leaveFormerAccount(keepsMarks: true)
            self?.sourcesChanged()
        }
    }

    /// The server took a request of this sign-in: a doubt, also one that
    /// already offered a new sign-in, was wrong or is over.
    private func endDoubt() {
        guard sessionSuspect else { return }
        sessionSuspect = false
        needsReauth = false
        serverWasUpdated = false
        errorMessage = nil
        Logger.library.notice("ABS session RECOVERED, a request went through")
    }

    /// A password sign-in of an earlier build left the server's renewal
    /// cookie in the store of the app's requests. It goes as soon as the
    /// stored address is known: at the start, or when the access is read
    /// again after the first unlock.
    private static func sweepCookies(ofStored address: String) {
        guard !address.isEmpty, let url = normalizedURL(from: address) else { return }
        ABSCookieSweep.sweep(server: url)
    }

    /// Reads the access again while it is unknown. Returns true when it now
    /// reads as signed in: the client has its address and token, and the
    /// caller loads the library. A missing access ends as signed out.
    @discardableResult
    func rereadIfUnknown() -> Bool {
        guard accessUnknown else { return false }
        let (storedURL, storedToken) = ABSStoredAccess.settled(readKeychain)
        let state = SignInState.of(url: storedURL, token: storedToken)
        guard !state.unknown else { return false }
        let storedURLString = storedURL.secret?.reveal() ?? ""
        serverURLString = storedURLString
        Self.sweepCookies(ofStored: storedURLString)
        let storedAddress = Self.normalizedURL(from: storedURLString)
        if ABSStoredAccess.wasTakenBack, state.signedIn, let storedAddress {
            // A title that plays on would write its place after it was laid
            // away; at the start none plays yet.
            ServerLeaving.endPlayer(ItemNamespace.isAudiobookshelf, replaced: true, player: nil)
            noteTheOneBefore(at: storedAddress.absoluteString)
        }
        noteStored(storedURLString, unknown: false)
        // As at the start: a token only beside its address.
        if let url = storedAddress {
            apiClient.updateBaseURL(url)
            if let token = storedToken.secret { apiClient.updateToken(token) }
            apiClient.updateRenewal(read: storedToken == .missing ? .missing : renewalDoor.read())
        }
        apiClient.accessUnknown = false
        accessUnknown = false
        isLoggedIn = state.signedIn
        Logger.library.notice("ABS access read again: signedIn=\(state.signedIn, privacy: .public)")
        return state.signedIn
    }

    /// Translates technical connection errors into clear, actionable messages
    /// for onboarding.
    private static func friendlyMessage(for error: Error) -> String {
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain {
            switch nsError.code {
            case NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed:
                return String(localized: "Server address not found. Please check the address (typo? correct domain?).")
            case NSURLErrorCannotConnectToHost, NSURLErrorTimedOut:
                return String(localized: "Server unreachable. Is Audiobookshelf running, and is the server reachable from this network?")
            case NSURLErrorNotConnectedToInternet, NSURLErrorDataNotAllowed:
                return String(localized: "No internet connection. Please check your network and try again.")
            case NSURLErrorSecureConnectionFailed, NSURLErrorServerCertificateUntrusted,
                 NSURLErrorServerCertificateHasBadDate, NSURLErrorServerCertificateHasUnknownRoot:
                return String(localized: "Secure connection failed (certificate problem). Is HTTPS set up correctly on the server?")
            default:
                break
            }
        }
        if let apiError = error as? APIError {
            switch apiError {
            case .http(401, _):
                return String(localized: "The server rejected the API token. Please check the token or create a new one.")
            case .decoding:
                return String(localized: "No Audiobookshelf server responds at this address. Please check the address.")
            default:
                break
            }
        }
        return ErrorSentence.of(error)
    }

    /// The sentence when the sign-in could not be stored, with the status
    /// the keychain reported.
    nonisolated static func notStoredSentence(status: OSStatus?) -> String {
        ErrorSentence.notStored(status: status)
    }

    /// The one way a client of the server comes into being: the shared one
    /// at the start, a fresh one for every sign-in.
    static func makeClient(baseURL: URL, token: Secret?) -> APIClient {
        APIClient(baseURL: baseURL, token: token)
    }

    /// The address whose ways of signing in are being read.
    private var askingMethodsAt: String?

    /// Reads the ways of signing in the typed server offers. A read that
    /// fails leaves none known and writes its reason to the log; the form
    /// then offers what it offers without them. One question at a time per
    /// address: the form asks from each of its sections.
    func checkSignInMethods() async {
        let typed = serverURLString
        guard askingMethodsAt != typed else { return }
        askingMethodsAt = typed
        defer { if askingMethodsAt == typed { askingMethodsAt = nil } }
        guard let url = Self.normalizedURL(from: typed) else {
            signInMethods = nil
            return
        }
        let methods: ABSSignInMethods
        do {
            methods = try await Self.makeClient(baseURL: url, token: nil).fetchSignInMethods()
        } catch {
            guard !error.isCancellation else { return }
            Logger.library.notice("AUTH sign-in methods unread host=\(url.host ?? "-", privacy: .public) reason=\(FailureReason.of(error), privacy: .public)")
            if serverURLString == typed { signInMethods = nil }
            return
        }
        // The field may have changed while the server answered.
        guard serverURLString == typed else { return }
        signInMethods = (typed, methods)
    }

    /// Signs out with address and token deleted, each once through the
    /// seam (the token by `logout()`), and reads both back: a delete that
    /// did not hold is named in the log, never taken as done.
    private func signOutLeavingNoPair() {
        deleteKey(KeychainKey.serverURL)
        // The marks stay in their queue: the sign-in that ends here takes
        // back the last note, which must be its own, and nobody chose to
        // leave. The next sign-in judges them.
        signOut(keepsMarks: true)
        let address = KeychainStore.read(forKey: KeychainKey.serverURL) == .missing ? "gone" : "stands"
        let token = KeychainStore.read(forKey: KeychainKey.apiToken) == .missing ? "gone" : "stands"
        Logger.library.notice("AUTH sign-out read back address=\(address, privacy: .public) token=\(token, privacy: .public)")
    }

    /// Puts the address before back into the keychain when a token was not
    /// taken; with none before, the new one goes. Says whether it held; the
    /// caller signs out when it did not, so no pair is left mixed.
    private func putBackAddress(_ address: String?) -> Bool {
        guard let address else {
            deleteKey(KeychainKey.serverURL)
            return true
        }
        return saveAddress(address)
    }

    /// Connects via username/password (POST /login → token) OR with a directly
    /// entered API token; the connection is then verified via a library fetch
    /// and the token stored in the keychain.
    ///
    /// The sign-in runs on a fresh client without a token: the shared one
    /// still carries the token of the server signed in before, and the new
    /// address may name another server. Only a sign-in that worked hands
    /// address and token to the shared client; one that failed leaves it as
    /// it was, also for the same address.
    func connect() async {
        errorMessage = nil
        guard let url = Self.normalizedURL(from: serverURLString) else {
            errorMessage = String(localized: "Please enter a valid server address, e.g. https://audio.example.com")
            return
        }

        let turn = beginTurn(.connect)
        defer { endTurn(turn) }
        let trial = Self.makeClient(baseURL: url, token: nil)

        let tokens: SignInTokens
        var name = ""
        switch loginMode {
        case .password:
            let user = SourcePageWrite.typed(username)
            name = user
            guard !user.isEmpty, !password.isEmpty else {
                errorMessage = String(localized: "Please enter username and password.")
                return
            }
            do {
                tokens = try await trial.login(username: user, password: password)
            } catch APIError.http(401, _) {
                say(await AccessGuard.sentence(after: String(localized: "Login failed. Please check username and password."),
                                               address: url.absoluteString), of: turn)
                return
            } catch {
                say(await AccessGuard.sentence(after: Self.friendlyMessage(for: error), address: url.absoluteString,
                                               redirect: (error as? any SaysForeignRedirect)?.foreignRedirect), of: turn)
                return
            }
        case .token:
            let trimmedToken = SourcePageWrite.typed(apiToken)
            guard !trimmedToken.isEmpty else {
                errorMessage = String(localized: "Please enter an API token.")
                return
            }
            tokens = SignInTokens(access: Secret(trimmedToken), renewal: nil)
        }
        await adopt(tokens, at: url, trial: trial, name: name, turn: turn)
    }

    /// Which sign-in is the person's last word: one that waited for its
    /// server stores and says nothing once they signed out or pressed again.
    private let turns = SignInTurns()

    private func beginTurn(_ way: SignInWay) -> Int {
        running = way
        return turns.begin()
    }

    /// The progress of a newer sign-in stays.
    private func endTurn(_ turn: Int) {
        if turns.holds(turn) { running = nil }
    }

    private func say(_ sentence: String, of turn: Int) {
        if turns.holds(turn) { errorMessage = sentence }
    }

    /// Signs in through the server's single sign-on (`ABSSSOFlow`) in the
    /// system's sign-in window. The token it brings ends in the same steps
    /// as a password's (`adopt`). A flow the person cancels leaves no
    /// message; a failed one says what failed and writes its reason to the
    /// log.
    func connectWithSSO(window: any SignInWindow) async {
        errorMessage = nil
        guard let url = Self.normalizedURL(from: serverURLString) else {
            errorMessage = String(localized: "Please enter a valid server address, e.g. https://audio.example.com")
            return
        }
        // Nothing goes to a public plain address without the person's
        // consent, at this door too, not only in the form before it.
        guard CleartextConsent.mayReach(url.absoluteString) else {
            errorMessage = ErrorSentence.of(CleartextRefusal(host: url.host ?? ""))
            return
        }
        let turn = beginTurn(.singleSignOn)
        defer { endTurn(turn) }
        let flow = HTTP.SignInFlow()
        defer { flow.close() }
        let tokens: SignInTokens
        do {
            tokens = try await ABSSSOFlow(fetch: { try await flow.data(for: $0) },
                                         window: window).run(server: url)
        } catch let failure as ABSSSO.Failure {
            Logger.library.notice("AUTH sso failed host=\(url.host ?? "-", privacy: .public) step=\(String(describing: failure), privacy: .public)")
            say(Self.sentence(for: failure), of: turn)
            return
        } catch {
            guard !error.isCancellation else {
                Logger.library.notice("AUTH sso cancelled host=\(url.host ?? "-", privacy: .public)")
                return
            }
            Logger.library.notice("AUTH sso failed host=\(url.host ?? "-", privacy: .public) reason=\(FailureReason.of(error), privacy: .public)")
            say(await AccessGuard.sentence(after: Self.friendlyMessage(for: error), address: url.absoluteString), of: turn)
            return
        }
        await adopt(tokens, at: url, trial: Self.makeClient(baseURL: url, token: nil), turn: turn)
    }

    /// What a failed single sign-on tells the person.
    static func sentence(for failure: ABSSSO.Failure) -> String {
        switch failure {
        case .returnAddressRefused:
            return String(localized: "This server does not let Mär return from its single sign-on. Its administrator can add maer://oauth to the allowed redirect URIs.")
        case .providerNotSecure:
            return String(localized: "The sign-in page of this server's provider is not secured with HTTPS. Mär does not open it.")
        case .startUnanswered, .exchangeUnanswered:
            return String(localized: "The server did not answer the single sign-on as expected. Please try again.")
        case .windowUnavailable:
            return String(localized: "The sign-in window could not be opened. Please try again.")
        case .refusedBySignIn:
            return String(localized: "The sign-in was refused. Please check your account at the provider.")
        case .foreignState, .noCode:
            return String(localized: "The sign-in came back without a valid answer. Please try again.")
        case .flowUnknown:
            return String(localized: "The server no longer knows this sign-in. Please try again.")
        case .needsRenewal:
            return String(localized: "This server gave an access that expires without a way to renew it. Please use an API key.")
        }
    }

    /// Hands a token a sign-in obtained to the shared client once the server
    /// answered with it. Every way of signing in ends here, so the rule of
    /// an account switch holds for each of them. `name` is the one typed
    /// with a password; the other ways know none. `turn` was taken before
    /// the first question and is asked right before the first write.
    private func adopt(_ tokens: SignInTokens, at url: URL, trial: APIClient, name: String = "", turn: Int) async {
        let token = tokens.access
        trial.updateToken(token)
        do {
            _ = try await trial.fetchLibraries()
            // Whether this is another server than the one signed in before,
            // by the one rule of a switch.
            // Another user at the same address is another account
            // (`ServerAddressSwitch.verdict`): the user's id is asked once. A
            // stored sign-in whose user is not noted (a build before the
            // note) asks the server with the stored token. An ask that fails
            // says nothing: what waits stays until `learnUser` knows.
            let formerAddress = apiClient.baseURL.absoluteString
            let serverSwitched = ServerAddressSwitch.isSwitch(from: formerAddress, to: url.absoluteString)
            // An access there but not readable now is an access (unknown is
            // never empty). The same access is the same person.
            var sameAccess = false
            let formerAccess: Bool
            var formerToken: Secret?
            // What was made under the other scheme of this server is under
            // its name of now before it is held or forgotten.
            await syncQueue.normalizeServers()
            switch KeychainStore.read(forKey: KeychainKey.apiToken) {
            case .value(let value):
                formerAccess = !value.isEmpty
                formerToken = value
                sameAccess = value == token && !serverSwitched
            case .unreadable, .undecodable: formerAccess = true
            case .missing: formerAccess = false
            }
            let (answer, byServer) = await Self.userId(of: trial, side: "new", token: token)
            var former = ServerAddressSwitch.Person(id: AppStorageKeys.string(AppStorageKeys.absSignedInUser) ?? "",
                                                    name: AppStorageKeys.string(AppStorageKeys.absSignedInName) ?? "")
            if former.id.isEmpty, formerAccess, !serverSwitched,
               // An access that has ended still says to whom it was given.
               case .id(let stored) = await Self.userId(of: apiClient, side: "stored", token: formerToken).answer {
                former.id = stored
            }
            // Nobody known is an answer that has to hold as well: the question
            // of this run (`learnUser`) can have named them meanwhile, and
            // what they left would lie here under nobody's name.
            if former.id.isEmpty { former.id = AppStorageKeys.string(AppStorageKeys.absSignedInUser) ?? "" }
            // Before another server nothing is asked there any more: the
            // access alone says who leaves.
            if former.id.isEmpty, serverSwitched, let formerToken { former.id = SignInTokens.person(in: formerToken).id }
            // Without an id the names in the two accesses confirm the same
            // person, also where none was typed (single sign-on, a token).
            // Only confirm: the server may have renamed the user.
            var signedName = name
            if former.id.isEmpty, !serverSwitched {
                let before = former.name.isEmpty ? formerToken.map { SignInTokens.person(in: $0).name } ?? "" : former.name
                let now = name.isEmpty ? SignInTokens.person(in: token).name : name
                if ServerAddressSwitch.verdict(former: .init(name: before), answer: .carriesNone, name: now) == .same {
                    (former.name, signedName) = (before, now)
                }
            }
            // The server a stand names; none before the first sign-in, and
            // then nobody was there before.
            let formerServer = AppStorageKeys.string(AppStorageKeys.absSignedInServer)
            let userId: String? = if case .id(let id) = answer { id } else { nil }
            let verdict: ServerAddressSwitch.Verdict = if serverSwitched { .another }
                else if sameAccess && (userId == nil || former.id.isEmpty) { .same }
                else if formerServer == nil && !former.isKnown { .same }
                else { ServerAddressSwitch.verdict(former: former, answer: answer, name: signedName) }
            let switched = verdict == .another
            let queue = syncQueue
            // An open question about the sign-in before is answered with this
            // one: the lists may still be of who was there before it.
            let open = AppStorageKeys.bool(AppStorageKeys.absUserUnanswered)
            let another = switched || (open && queue.leftAccounts.persons(at: formerAddress).contains {
                ServerAddressSwitch.verdict(former: $0, answer: answer, name: name) == .another
            })
            // The same user under a new address: both servers named the same
            // id after their sign-in, and it is one made by chance, or the
            // person entered the address the app named for their server. For
            // everything here it is another server, only what waits goes on.
            // The note of an older build may be left over from a sign-in
            // before; an access that names somebody else says so.
            let accessNames = formerToken.map { SignInTokens.person(in: $0).id } ?? ""
            let leftAddress: String? = if !open, byServer, let userId, let formerServer, former.id == userId,
                accessNames.isEmpty || accessNames == userId,
                AppStorageKeys.string(AppStorageKeys.absUserByServer) == userId,
                ServerAddressSwitch.isRandomId(userId) || NamedAddress.isNamed(url.absoluteString, for: formerServer),
                ServerAddressSwitch.isSwitch(from: formerServer, to: url.absoluteString) { formerServer } else { nil }
            // Whose the waiting stands are is noted in the same step where a
            // later answer decides, or a later sign-in back at that server;
            // taken back when this sign-in does not hold. Also a person nobody
            // can name: without a note theirs would go to the next one there.
            // And one who is known: what waits of theirs waits for them.
            let noted = verdict == .same ? nil : formerServer
            func noteOpen(_ open: Bool) { AppStorageKeys.set(open ? true : nil, for: AppStorageKeys.absUserUnanswered) }
            let leftServer = formerServer ?? formerAddress
            let leaving = AccountStamp(service: .audiobookshelf, server: leftServer, user: former.id,
                                       change: AppStorageKeys.absAccountChanges(at: leftServer), name: former.name)
            // From here on it writes, and waits for nothing until it stands.
            guard turns.holds(turn) else {
                Logger.library.notice("AUTH sign-in answer kept nothing host=\(url.host ?? "-", privacy: .public): signed out or signed in again while it ran")
                return
            }
            if verdict != .same {
                // What an older build left without a name is still theirs,
                // before the next one's name could come over it.
                queue.nameOwn(as: leaving)
                BookmarkQueue.shared.nameOwn()
            }
            if let noted {
                queue.leftAccounts.note(former, server: noted, change: AppStorageKeys.absAccountChanges(at: noted),
                                        takesMarks: true, latest: queue.latestStand(at: noted),
                                        answered: switched && !serverSwitched)
            }
            if answer == .notRead, verdict != .same { noteOpen(true) }
            var holds = false
            defer {
                if !holds {
                    if let noted { queue.leftAccounts.takeBack(server: noted) }
                    noteOpen(open)
                }
            }
            // Another user at the same server: its queued stands are held
            // before the new token holds, in the same step, on the device.
            if switched, !serverSwitched { queue.holdForSwitch(server: formerAddress, toUser: userId) }
            // Marked before the token is stored: a start that finds the hold
            // lays the stands of the user before away for them rather than
            // send them with another account's token (never one account's
            // data in another). OLD below releases without that.
            if switched, !serverSwitched { queue.markSwitched(server: formerAddress) }
            // The address goes into the keychain before the token: an address
            // not stored would leave the address before beside the new token
            // after the next start. Then nothing is stored and the sign-in
            // before stands.
            // An address before that is there but cannot be read now is an
            // address (unknown is never empty): nothing is stored, so it is
            // never deleted on the way back. A damaged one never heals: the
            // sign-in goes on as without one, and the way back has nothing
            // to put back.
            let heldAddress: String?
            var damagedAddress = false
            switch readKeychain(KeychainKey.serverURL) {
            case .value(let value): heldAddress = value.reveal()
            case .missing: heldAddress = nil
            case .undecodable:
                heldAddress = nil
                damagedAddress = true
                Logger.library.error("AUTH address before damaged host=\(url.host ?? "-", privacy: .public): the sign-in goes on without it")
            case .unreadable:
                queue.release(server: formerAddress)
                Logger.library.error("AUTH sign-in not taken host=\(url.host ?? "-", privacy: .public) reason=the address before cannot be read")
                errorMessage = String(localized: "The server access can be read once this device is unlocked.")
                return
            }
            // The whole sign-in first, in one write, with the one before:
            // where the app ends before this one stands, the next start puts
            // that back, never the address of one beside the access or the
            // renewal token of the other (`ABSStoredAccess`).
            let itemBefore = ABSStoredAccess.standing()
            let heldAccess = readKeychain(KeychainKey.apiToken)
            guard ABSStoredAccess(address: url.absoluteString, access: token, renewal: tokens.renewal,
                                  former: .init(address: heldAddress, access: heldAccess.secret,
                                                accessUnread: heldAccess == .unreadable, renewal: renewalDoor.read().secret)).save() else {
                queue.release(server: formerAddress)
                Logger.library.error("AUTH sign-in not taken host=\(url.host ?? "-", privacy: .public) reason=the sign-in was not stored")
                errorMessage = Self.notStoredSentence(status: KeychainStore.failedStatus(forKey: KeychainKey.apiAccess))
                return
            }
            // What the item names as before is what the app notes now.
            AppStorageKeys.set(nil, for: AppStorageKeys.absSignInUnfinished)
            guard saveAddress(url.absoluteString) else {
                ABSStoredAccess.putBack(itemBefore)
                queue.release(server: formerAddress)
                Logger.library.error("AUTH sign-in not taken host=\(url.host ?? "-", privacy: .public) reason=the address was not stored")
                errorMessage = Self.notStoredSentence(status: KeychainStore.failedStatus(forKey: KeychainKey.serverURL))
                return
            }
            // The token is stored and read back before it holds: a keychain
            // that kept the token before keeps the user before (the queue is
            // released, nothing forgotten); none stored goes on as a switch.
            let stored = storeToken(token)
            if stored == .old || stored == .unreadable {
                // The address before goes back beside the token before. When
                // it cannot, no pair is left mixed: address and token go, and
                // the sign-in ends signed out.
                guard !damagedAddress, putBackAddress(heldAddress) else {
                    queue.release(server: formerAddress)
                    Logger.library.error("AUTH sign-in not taken host=\(url.host ?? "-", privacy: .public) reason=the token was not stored and the address before could not be put back; address and token go")
                    signOutLeavingNoPair()
                    // Where the keychain keeps the access, it says that.
                    if errorMessage == nil { errorMessage = String(localized: "Signed out.") }
                    return
                }
                ABSStoredAccess.putBack(itemBefore)
                queue.release(server: formerAddress)
                Logger.library.error("AUTH sign-in not taken host=\(url.host ?? "-", privacy: .public) reason=the token was not stored, the one before stands or cannot be read")
                errorMessage = stored == .old
                    ? Self.notStoredSentence(status: KeychainStore.failedStatus(forKey: KeychainKey.apiToken))
                    : String(localized: "The server access can be read once this device is unlocked.")
                return
            }
            // A sign-in that holds only until the app ends says so on the
            // card of the session; one that stored its token ends that.
            if stored == .none {
                ABSStoredAccess.forget()
                Logger.library.error("AUTH sign-in token not stored host=\(url.host ?? "-", privacy: .public): it holds for this run only")
                signInNotKept = Self.notStoredSentence(status: KeychainStore.failedStatus(forKey: KeychainKey.apiToken))
            } else {
                signInNotKept = nil
            }
            holds = true
            signIns += 1
            userLearned = answer != .notRead
            // Before the client takes the next access: what still waits of
            // the account before must not go out with it, also while nobody
            // knows whether it is another one.
            if verdict != .same {
                let turn = MusicAccountSwitch.noteAudiobookshelfSwitch()
                if verdict == .unknown { openTurns.append((turn, former)) }
            }
            // Another server's answer says nothing about them.
            if serverSwitched { openTurns = [] }
            joinTurns(answer: answer, name: name)
            // The positions kept on the device name no account: at every
            // change of the server, and while it is not known that the same
            // person signed in, those of the one before wait for them
            // (`HeldStands`). Another address may be the same server, whose
            // books carry the same ids. A player of another person ends
            // first, so the place of its stop goes along; one that plays on
            // is noted. The same user under a new address gets them back
            // below.
            let places = HeldStands(defaults: AppStorageKeys.store)
            if another { ServerLeaving.endPlayer(ItemNamespace.isAudiobookshelf, replaced: true, player: nil) }
            if verdict != .same {
                let player = AppSession.shared.playerCoordinator
                // may be nil: nothing is in the player
                let playing = player.activeItem?.id ?? player.viewModel?.item?.id
                if serverSwitched { places.layOldOfOtherServers(than: leftServer, owner: HeldStands.ownerOfBooks()) }
                places.takeLastTitles(from: leaving, playing: playing)
                places.take(from: leaving, playing: playing)
                heldHistory?.layDown(for: leaving, playing: playing)
            }
            // Kept across starts too: a bookmark queued at a server that
            // names no user knows its account by this count. An arrival from
            // another server counts as well: who was here before is unknown.
            if verdict != .same { AppStorageKeys.noteABSAccountChange(at: url.absoluteString) }
            // The shared client takes the server only now that it answered,
            // and its headers of this sign-in are laid down before it asks.
            ServerHeaders.finishAttempt(signedIn: true)
            apiClient.updateBaseURL(url)
            apiClient.updateToken(token)
            // The renewal token comes with an expiring access and replaces
            // the one of the sign-in before; a sign-in with the long-lived
            // token holds none, so none of an earlier sign-in is left for
            // the next start. Nor is one stored whose access was not. The
            // sign-in is the person's act.
            if let renewal = tokens.renewal, stored == .new { renewalDoor.saveRenewal(renewal) } else { renewalDoor.deleteRenewal() }
            apiClient.updateRenewal(tokens.renewal)
            // A WORKING address goes into the known-server register.
            // Only on success, never credentials, never logged.
            KnownServers.remember(url.absoluteString, service: .audiobookshelf)
            let nowMs = Date().timeIntervalSince1970 * 1000
            // Whoever leaves to somebody else may sign in here or elsewhere
            // later; then what waits of theirs goes on there.
            if switched, !open, let formerServer, !former.id.isEmpty, former.id != userId, accessNames.isEmpty || accessNames == former.id,
               AppStorageKeys.string(AppStorageKeys.absUserByServer) == former.id {
                AddressMoves(defaults: AppStorageKeys.store).leaves(formerServer, user: former.id)
            }
            // What waits of the one who signs in comes along, from the
            // address of just now or from one they left before.
            var goesOn = leftAddress != nil
            if byServer, let userId, AddressMoves(defaults: AppStorageKeys.store).signedIn(userId, at: url.absoluteString, atMs: {
                max(nowMs, queue.latestStand(at: $0))
            }) {
                goesOn = true
                Logger.library.notice("AUTH a user who left another address signed in here: what waits of theirs goes on")
            }
            if let leftAddress, let userId {
                queue.leftAccounts.queuedMarksMove()
                AddressMoves(defaults: AppStorageKeys.store).note(from: leftAddress, to: url.absoluteString, user: userId,
                                                                  atMs: max(nowMs, queue.latestStand(at: leftAddress)))
                Logger.library.notice("AUTH the same user under a new address: what waits goes on there")
            }
            // The sign-in stands from here on, in the same step as the note
            // of its server and its user: before it, a start puts back the
            // one those notes are still of. Where it cannot be finished the
            // next start goes back all the same, past the notes below.
            let isFinished = ABSStoredAccess.finish()
            AppStorageKeys.set(isFinished ? nil : ABSStoredAccess.noted, for: AppStorageKeys.absSignInUnfinished)
            if !isFinished {
                Logger.library.error("AUTH sign-in not finished host=\(url.host ?? "-", privacy: .public): it holds for this run only")
                signInNotKept = Self.notStoredSentence(status: KeychainStore.failedStatus(forKey: KeychainKey.apiAccess))
            }
            AppStorageKeys.noteABSSignIn(url.absoluteString, nowMs: nowMs)
            noteUser(userId, byServer: byServer, name: signedName, former: former, verdict: verdict)
            // Before one made here from now on, or the older one came later.
            if goesOn { queue.leftAccounts.settleMarks() }
            // Only what waits for the answer needs the question again.
            let isOpenNow = answer == .notRead && (open || verdict != .same)
            noteOpen(isOpenNow)
            // The moment stands with it, and where nobody is known: the first
            // sign-in here has nobody before, and what is heard names nobody.
            // Noted for somebody known, a later question would begin too early.
            if isOpenNow || (answer == .notRead && (AppStorageKeys.string(AppStorageKeys.absSignedInUser) ?? "").isEmpty) { StandPerson.opens() }
            places.settleLastTitles()
            places.settle()
            if answer != .notRead { StandPerson.isAnswered(isUnnamed: places.isUnnamed) }
            heldHistory?.settle()
            apiToken = ""
            password = ""
            isLoggedIn = true
            // A SUCCESSFUL sign-in ends the doubt and its sentence, also of
            // one that began while it ran: the probe loop no longer runs
            // once `needsReauth` is set, so nothing else clears them.
            errorMessage = nil
            sessionSuspect = false
            needsReauth = false
            serverWasUpdated = false
            accessUnknown = false
            apiClient.accessUnknown = false
            Logger.library.notice("AUTH signed in host=\(url.host ?? "-", privacy: .public) switched=\(switched, privacy: .public) unknown=\(verdict == .unknown, privacy: .public)")
            // The titles of the former server leave the widget and the
            // device's search, as at a sign out, before the sources change,
            // so a pass for the new server writes after them; a sign-in
            // again to the same server keeps them, and so does one where
            // nobody can tell the two apart: only another person's go.
            if another { await leaveFormerAccount(keepsMarks: !switched || goesOn) }
            // The stands the user before queued at this server stay theirs;
            // another server keeps its own waiting under its name.
            if switched, !serverSwitched {
                await queue.forgetPending(onServer: formerAddress)
                queue.release(server: formerAddress)
            }
            // The same user under a new address keeps both.
            if verdict != .same, leftAddress == nil { await forgetWhatTheServerNamed() }
            // The same server under its other scheme, or the same user under
            // a new address: their stands follow.
            if !serverSwitched || goesOn { await queue.normalizeServers() }
            // The book tab appears live once the source exists.
            sourcesChanged()
        } catch {
            Logger.library.notice("AUTH sign-in not taken host=\(url.host ?? "-", privacy: .public) reason=\(FailureReason.of(error), privacy: .public)")
            say(await AccessGuard.sentence(after: Self.friendlyMessage(for: error), address: url.absoluteString,
                                           redirect: (error as? any SaysForeignRedirect)?.foreignRedirect), of: turn)
        }
    }

    /// Notes who is signed in now. Without an id the one from before stays
    /// for the same person only, and so does the name.
    /// `byServer`: the server named the id, it was not read out of the access.
    private func noteUser(_ id: String?, byServer: Bool, name: String, former: ServerAddressSwitch.Person, verdict: ServerAddressSwitch.Verdict) {
        func kept(_ now: String?, _ before: String) -> String? {
            if let now, !now.isEmpty { return now }
            return verdict == .same && !before.isEmpty ? before : nil
        }
        let noted = kept(id, former.id)
        Self.name(noted)
        AppStorageKeys.set(kept(name, former.name), for: AppStorageKeys.absSignedInName)
        // The same person keeps an id the server named before. Never left
        // missing beside an id: the next start would take that for the
        // server's word (`HeldStands.reviewOld`).
        if byServer || verdict != .same || AppStorageKeys.string(AppStorageKeys.absUserByServer) != noted {
            AppStorageKeys.set(byServer ? id : "", for: AppStorageKeys.absUserByServer)
        }
    }

    /// Notes the id of the person signed in, and says so where it is a new
    /// one: what names a person and was read before is asked again.
    private static func name(_ id: String?) {
        let before = AppStorageKeys.string(AppStorageKeys.absSignedInUser)
        AppStorageKeys.set(id, for: AppStorageKeys.absSignedInUser)
        if id != before { NotificationCenter.default.post(name: StandPerson.becameKnown, object: nil) }
    }

    /// What the server named for the person who leaves and the device kept:
    /// the copies of the bookmarks, asked for anew, and the places with the
    /// downloads, where an offline start would begin.
    private func forgetWhatTheServerNamed() async {
        BookmarkQueue.shared.forgetLists(of: ItemNamespace.isAudiobookshelf)
        await DownloadManager.shared.forgetPlaces(of: ItemNamespace.isAudiobookshelf)
    }

    /// Another account holds the server now. `keepsMarks` where the marks
    /// queued now are of the person signed in, set since they signed in.
    private func leaveFormerAccount(keepsMarks: Bool = false) async {
        await Self.forgetFormerServer(keepsMarks: keepsMarks, replaced: true)
    }

    /// Counts the sign-ins and the sign-outs, so an answer about one that
    /// has ended decides nothing.
    private var signIns = 0
    private var asksForUser = false
    /// Whether this run knows that the server names nobody or noted whom.
    private var userLearned = false
    /// The accounts this run left without knowing whether the next one is
    /// the same person's (`MusicAccountSwitch`).
    private var openTurns: [(turn: Int, person: ServerAddressSwitch.Person)] = []

    /// Asks who is signed in, before a pass sends what waits and never by
    /// itself: where the question at the sign-in failed, and once per run
    /// where nobody is noted (a sign-in of a build before the note), while
    /// the access still holds. Nobody noted: the answer is kept, nothing
    /// else. After an open question the same person sends what waits; for
    /// another one the switch is made up for. No answer changes nothing.
    func learnUser() async {
        func isOpen() -> Bool { AppStorageKeys.bool(AppStorageKeys.absUserUnanswered) }
        let noted = AppStorageKeys.string(AppStorageKeys.absSignedInUser) ?? ""
        // One made by chance counts under a new address only once the server
        // itself named it, so a sign-in from before that note asks once too.
        let missing = !userLearned && (noted.isEmpty
            || (ServerAddressSwitch.isRandomId(noted) && AppStorageKeys.string(AppStorageKeys.absUserByServer) != noted))
        guard isOpen() || missing, let token = apiClient.token, !token.isEmpty, !asksForUser else { return }
        asksForUser = true
        defer { asksForUser = false }
        let asked = signIns
        let (answer, byServer) = await Self.userId(of: apiClient, side: "signed in", token: token)
        guard answer != .notRead, asked == signIns else { return }
        userLearned = true
        let userId: String? = if case .id(let id) = answer { id } else { nil }
        guard isOpen() else {
            if let userId, noted.isEmpty { Self.name(userId) }
            AppStorageKeys.set(byServer ? userId : "", for: AppStorageKeys.absUserByServer)
            // Also where the server names nobody: that is an answer.
            if noted.isEmpty { syncQueue.nameOwn(as: AccountStamp.now(.audiobookshelf)) }
            HeldStands(defaults: AppStorageKeys.store).settleLastTitles()
            HeldStands(defaults: AppStorageKeys.store).settle()
            StandPerson.isAnswered(isUnnamed: HeldStands(defaults: AppStorageKeys.store).isUnnamed)
            heldHistory?.settle()
            return
        }
        let name = AppStorageKeys.string(AppStorageKeys.absSignedInName) ?? ""
        let left = syncQueue.leftAccounts.persons(at: serverAddress)
        let verdicts = left.map { ServerAddressSwitch.verdict(former: $0, answer: answer, name: name) }
        noteUser(userId, byServer: byServer, name: name, former: left.last ?? .init(), verdict: verdicts.last ?? .same)
        AppStorageKeys.set(nil, for: AppStorageKeys.absUserUnanswered)
        joinTurns(answer: answer, name: name)
        let another = verdicts.contains(.another)
        Logger.library.notice("AUTH the question who signed in is answered switched=\(another, privacy: .public)")
        // The player of another person ends before its title leaves the
        // stock, or it would write its place into it again.
        if another { ServerLeaving.endPlayer(ItemNamespace.isAudiobookshelf, replaced: true, player: nil) }
        HeldStands(defaults: AppStorageKeys.store).settleLastTitles()
        HeldStands(defaults: AppStorageKeys.store).settle()
        StandPerson.isAnswered(isUnnamed: HeldStands(defaults: AppStorageKeys.store).isUnnamed)
        heldHistory?.settle()
        // What nobody can tell apart stays and waits, only another person's goes.
        guard another else { return }
        syncQueue.leftAccounts.settleMarks()
        await leaveFormerAccount(keepsMarks: true)
        sourcesChanged()
    }

    /// The titles opened under an account that turned out to be the same
    /// person's go on reporting.
    private func joinTurns(answer: ServerAddressSwitch.UserAnswer, name: String) {
        guard answer != .notRead else { return }
        for left in openTurns where ServerAddressSwitch.verdict(former: left.person, answer: answer, name: name) == .same {
            MusicAccountSwitch.joinAudiobookshelfTurn(left.turn)
        }
        openTurns = []
    }

    /// The positions of an earlier sign-in here nobody can place, and the two
    /// things the person signed in can do with them.
    var unplacedStands: UnplacedStands? { syncQueue.unplaced() }
    func sendUnplaced(_ seen: UnplacedStands) async { await syncQueue.sendUnplaced(seen) }
    func removeUnplaced(_ seen: UnplacedStands) async { await syncQueue.removeUnplaced(seen) }

    /// What waits for this server beside the stands: the played marks, and
    /// the bookmarks nobody can tell whose they are.
    var waitingBesideStands: Int {
        let left = syncQueue.leftAccounts
        return left.waitingMarks() + BookmarkQueue.shared.unplacedCount(changes: left.changes(.unknown),
                                                                        open: AppStorageKeys.bool(AppStorageKeys.absUserUnanswered))
    }

    #if DEBUG
    /// Harness door: the two error states a sight check asks for by launch
    /// argument (`UITestSeed`), without a server. Rejected: the server
    /// answered and refused; otherwise: it is not answering.
    func _seedSessionState(rejected: Bool) {
        sessionSuspect = true
        needsReauth = rejected
        errorMessage = rejected
            ? String(localized: "Session expired. Please sign in again.")
            : String(localized: "Session expired, checking the server…")
    }
    #endif

    /// The 401 path: doubt, probe, and only offer a fresh sign-in once the
    /// server is demonstrably reachable and still rejects us. Nothing is
    /// deleted here. Not even then.
    func markSessionSuspect() {
        // An access that could not be read is no rejected one: the client
        // sends nothing then (`APIError.accessUnknown`), and no doubt starts.
        guard !sessionSuspect, !accessUnknown else { return }
        #if DEBUG
        // The seeded harness has no book server: its token lives only in
        // memory, so any 401 it meets says nothing about a sign-in.
        if UITestSeed.isActive { return }
        #endif
        sessionSuspect = true
        errorMessage = String(localized: "Session expired, checking the server…")
        Logger.library.warning("ABS session SUSPECT after 401 — token kept, probing")
        Task { await probeSession() }
    }

    /// Whether a rejection the probe heard offers a new sign-in: only while
    /// the session is still in doubt. A sign-in during the probe's wait
    /// clears the doubt, and the late rejection is of the token before.
    nonisolated static func rejectionOffersSignIn(stillSuspect: Bool) -> Bool { stillSuspect }

    /// Self-healing probe: as long as the server does not answer at all we
    /// stay suspect and try again later (the reverse-proxy start window);
    /// a clean answer resolves the doubt; a reachable server that still
    /// says 401 means the token is really invalid → offer re-auth.
    func probeSession() async {
        var delaySeconds: UInt64 = 5
        while sessionSuspect, !needsReauth {
            switch await apiClient.probeAuthorization() {
            case .authorized:
                endDoubt()
                return
            case .rejected:
                // An access without an expiry ends with the update to 3.0:
                // the person is told that, not that something expired.
                let updated = apiClient.holdsLongLivedAccess
                    ? ServerRelease.endedLongLivedAccess(version: await apiClient.serverVersion()) : false
                guard Self.rejectionOffersSignIn(stillSuspect: sessionSuspect) else { return }
                serverWasUpdated = updated
                needsReauth = true
                errorMessage = updated
                    ? ServerRelease.updatedSentence
                    : String(localized: "Session expired. Please sign in again.")
                Logger.library.warning("ABS session REJECTED by a reachable server — sign-in offered, token kept")
                return
            case .unreachable:
                // Exactly the homeserver-restart window: keep everything,
                // back off, try again (capped at a minute).
                try? await Task.sleep(nanoseconds: delaySeconds * 1_000_000_000)
                delaySeconds = min(delaySeconds * 2, 60)
            }
        }
    }

    /// The USER's sign-out. The played marks that wait are noted for the
    /// person who leaves: they go out once the same one signs in again.
    /// Where nobody is noted they go with the server.
    func logout() {
        let person = ServerAddressSwitch.Person(id: AppStorageKeys.string(AppStorageKeys.absSignedInUser) ?? "",
                                                name: AppStorageKeys.string(AppStorageKeys.absSignedInName) ?? "")
        if person.isKnown, let server = AppStorageKeys.string(AppStorageKeys.absSignedInServer) {
            syncQueue.leftAccounts.note(person, server: server, change: AppStorageKeys.absAccountChanges(at: server), takesMarks: true,
                                        latest: syncQueue.latestStand(at: server))
        }
        signOut()
    }

    /// The only path that may drop the token.
    private func signOut(keepsMarks: Bool = false) {
        // Signing out forgets the consent to send to a plain public address,
        // but for a private feed that has its login there.
        ServerLeaving.forgetConsent(serverAddress)
        // The item of the whole sign-in first, the access last: wherever the
        // app ends, no renewal token stays without its access.
        ABSStoredAccess.forget()
        renewalDoor.deleteRenewal()
        deleteKey(KeychainKey.apiToken)
        // Empty the client too. `isAvailable` (tab visibility, search
        // fan-out) must flip with the logout, not only the root switch.
        apiClient.clearToken()
        signIns += 1
        // A sign-in that still waits for its server is over, and the form
        // is free for the next one.
        turns.end()
        running = nil
        isLoggedIn = false
        sessionSuspect = false
        needsReauth = false
        serverWasUpdated = false
        accessUnknown = false
        apiClient.accessUnknown = false
        signInNotKept = nil
        // A sentence about the session that has just ended.
        errorMessage = nil
        // A keychain that kept the access signs in with it at the next
        // start: the form says so and a second sign-out can follow.
        if let status = KeychainStore.failedStatus(forKey: KeychainKey.apiToken) ?? renewalDoor.keptStatus()
            ?? KeychainStore.failedStatus(forKey: KeychainKey.apiAccess) {
            errorMessage = ErrorSentence.notRemoved(status: status)
            Logger.library.error("ABS logout by USER: the keychain keeps the access")
        } else {
            Logger.library.notice("ABS logout by USER — token removed from the keychain")
        }
        sourcesChanged()
        Task { await Self.forgetFormerServer(keepsMarks: keepsMarks) }
    }

    /// The user's id as the server names it (`api/me`): an answer without
    /// one and an ask that failed are two answers, each with a log line.
    /// Where the ask fails, the access itself may name it (`token`).
    /// `byServer` tells which of the two named an id.
    static func userId(of client: APIClient, side: String,
                       token: Secret?) async -> (answer: ServerAddressSwitch.UserAnswer, byServer: Bool) {
        do {
            guard let id = try await client.fetchUserId(), !id.isEmpty else {
                Logger.library.notice("AUTH user id unknown side=\(side, privacy: .public): the answer carries none")
                return (.carriesNone, false)
            }
            return (.id(id), true)
        } catch {
            Logger.library.error("AUTH user id not read side=\(side, privacy: .public) reason=\(FailureReason.of(error), privacy: .public): the access is read for it")
            let id = token.map { SignInTokens.person(in: $0).id } ?? ""
            return (id.isEmpty ? .notRead : .id(id), false)
        }
    }

    /// What a server leaves on the device beside its token: a player on one
    /// of its titles and the widget's rows (`ServerLeaving`, every row, as
    /// the welcome page follows), the books in the device's search, the shows
    /// and books shown and stored, and the sets the next first answer would
    /// compare with (the episodes of each show, the books and episodes held
    /// unfinished). A sign out and a
    /// sign-in to another server both forget it here.
    static func forgetFormerServer(keepsMarks: Bool = false, replaced: Bool = false, player: PlayerCoordinator? = nil) async {
        // In line, not waited for: the index takes seconds on iOS 27, and a
        // pass for the new server asked after runs after it. Asked before
        // the first wait below, or an end of the app in it loses the asking.
        if #available(iOS 27, *) { SpotlightIndex.forgetInLine() }
        // What the next account would send or compare with goes before the
        // first wait too: a read of its shows may begin in it.
        ServerLeaving.endPlayer(ItemNamespace.isAudiobookshelf, replaced: replaced, player: player)
        ABSPodcastProvider.shared.forgetServerSets(keepsMarks: keepsMarks)
        let library = AppSession.shared.libraryViewModel
        library.forgetHeldUnfinished()
        await ServerLeaving.forget(ItemNamespace.isAudiobookshelf, covers: .audiobookshelf, allRows: true, replaced: replaced, player: player)
        await library.forgetServer()
    }

    static func normalizedURL(from raw: String) -> URL? {
        var trimmed = SourcePageWrite.typed(raw)
        while trimmed.hasSuffix("/") { trimmed.removeLast() }
        guard !trimmed.isEmpty else { return nil }
        // The scheme in any case: "HTTPS://host" is an address with one.
        let lower = trimmed.lowercased()
        if !lower.hasPrefix("http://") && !lower.hasPrefix("https://") {
            trimmed = "https://" + trimmed
        }
        return URL(string: trimmed)
    }
}

/// What the stored address and token say about signing in. Either one
/// unreadable makes the answer unknown, and unknown keeps the person signed
/// in: a start before the first unlock after a restart must not look like a
/// sign-out. A missing value is a real answer and signs out.
nonisolated enum SignInState {
    static func of(url: KeychainRead, token: KeychainRead) -> (signedIn: Bool, unknown: Bool) {
        if url == .unreadable || token == .unreadable { return (true, true) }
        let signedIn = !(url.secret?.isEmpty ?? true) && !(token.secret?.isEmpty ?? true)
        return (signedIn, false)
    }
}

extension TokenStore {
    /// The app's keychain place of the Audiobookshelf token.
    static func store(_ token: String) -> Outcome {
        store(token, save: { KeychainStore.save($0, forKey: KeychainKey.apiToken) },
              read: { KeychainStore.read(forKey: KeychainKey.apiToken) })
    }
}
