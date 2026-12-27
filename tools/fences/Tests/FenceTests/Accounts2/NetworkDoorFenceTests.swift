// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

/// The files of a rule in which a passage stands, with how often, held
/// against the stock of places that may carry it.
private func places(of passage: String, stock: [String: Int], in files: [TreeFile]) -> [String] {
    var counts: [String: Int] = [:]
    for file in files {
        let count = file.code.components(separatedBy: passage).count - 1
        if count > 0 { counts[file.path] = count }
    }
    return StockDrift.findings(counts: counts, stock: stock)
}

/// A file of its own that carries a passage: the offender of a rule that
/// says where the passage may stand.
private func planted(_ text: String) -> TreeFile { TreeFile(path: "Sources/Networking/Planted.swift", text: text) }

extension SourceFences {
    /// Whether the network is there is asked at one door (`Reachability`),
    /// which a test answers; the monitor of the machine stands behind it.
    @Suite struct ReachabilityFenceTests {
        /// Who names the monitor, and why. A new file is a finding, and so
        /// is an entry that no longer names it.
        static let monitorReaders: [String: (count: Int, reason: String)] = [
            "Sources/Networking/Reachability.swift": (1, "the door itself"),
            "Sources/Networking/MaerSyncCarriers.swift": (1, "hands the monitor to the sync session as its path source, it reads nothing"),
            "Sources/Providers/RoutinePlayback.swift": (2, "a list page counts a routine's episodes synchronously; the start asks the door"),
            "Sources/Views/RootView.swift": (1, "shows: the offline banner observes it"),
            "Sources/Views/Podcasts/PodcastHelpers.swift": (2, "shows: the episode menu offers play and download by it"),
            "Sources/ViewModels/FreeCatalogStore.swift": (1, "decides: its load gates start a catalog pass by it"),
            "Sources/ViewModels/PlayerCoordinator.swift": (2, "decides synchronously: opening and the next item offline, a path change after a load failure"),
            "Sources/ViewModels/PlayerViewModel.swift": (1, "decides synchronously: a missing download restarts, a failed local file is streamed"),
            "Sources/Views/Podcasts/PodcastAutoContinue.swift": (1, "decides synchronously: offline the next episode is picked among the downloaded ones"),
            "Sources/Views/Music/Lyrics.swift": (1, "decides synchronously: offline the lyrics service is not asked"),
            "Sources/Views/Radio/RadioArtwork.swift": (2, "decides synchronously: a logo that does not serve is booked as a failure only online"),
        ]

        @Test("only the named files name the monitor, each with a reason, in both directions")
        func onlyTheNamedFilesNameTheMonitor() throws {
            let unexplained = Self.monitorReaders.filter { $0.value.reason.isEmpty }.map(\.key)
            #expect(unexplained.isEmpty, "\(unexplained)")
            let door = try Tree.shared.file("Sources/Networking/Reachability.swift")
            try Fence.wholeSet(try Tree.shared.sources(), offenders: [
                planted("let online = NetworkMonitor.shared.isConnected"),
                door.replacing("NetworkMonitor.shared.isConnected", with: "true"),
            ]) { files in
                places(of: "NetworkMonitor.shared", stock: Self.monitorReaders.mapValues(\.count), in: files)
            }
        }

        /// The services whose requests a test answers with a wire of its
        /// own: each asks the door before it asks the network.
        static let services = ["ArchiveRuntimeService", "FeedArtworkService", "RadioLogoService", "ArtistPortraitService",
                               "RadioArtworkService", "CoverArtArchive", "Artwork"].map { "Sources/Networking/\($0).swift" }

        @Test("every network path of the services asks the door")
        func everyServiceAsksTheDoor() throws {
            let files = try Tree.shared.files(Self.services)
            try Fence.wholeSet(files, offenders: files.map { $0.replacing("await Reachability.isConnected()", with: "true") }) { files in
                files.filter { !$0.code.contains("await Reachability.isConnected()") }.map { "\($0.path) does not ask the door" }
            }
        }

        @Test("only TestProcess answers whether the process runs under a test")
        func oneAnswerToUnderTest() throws {
            let key = "XCTestConfigurationFilePath"
            try Fence.wholeSet(try Tree.shared.sources(), offenders: [planted("let test = environment[\"\(key)\"] != nil")]) { files in
                places(of: key, stock: ["Sources/Models/TestProcess.swift": 1], in: files)
            }
        }
    }

    /// What goes out leaves through one place each: a query, a socket, an
    /// upload, a header of a server, the access of an account.
    @Suite struct WayOutFenceTests {
        /// The forms that set a query beside `setQuery`.
        static let querySetters = ["queryItems =", "queryItems?.append", "queryItems.append", "percentEncodedQuery ="]

        @Test("a query is set only in QueryValues, so a plus in a value travels encoded")
        func onlyOnePlaceSetsAQuery() throws {
            let home = "Sources/Models/QueryValues.swift"
            try Fence.wholeSet(try Tree.shared.sources(), offenders: [
                planted("comps?.queryItems = [\n]"), planted("comp.queryItems?.append(x)"),
                planted("comps.queryItems.append(x)"), planted("comps.percentEncodedQuery = raw"),
            ]) { files in
                Self.querySetters.flatMap { setter in
                    let isTheHomes = setter == "queryItems =" || setter == "percentEncodedQuery ="
                    return places(of: setter, stock: isTheHomes ? [home: 1] : [:], in: files).map { "\(setter) \($0)" }
                }
            }
        }

        @Test("a socket arises only at the HTTP door, which sets the limit of its upgrade")
        func aSocketArisesAtOneDoor() throws {
            try Fence.wholeSet(try Tree.shared.sources(), offenders: [planted("let task = session.webSocketTask(with: request)")]) { files in
                places(of: "webSocketTask(with:", stock: ["Sources/Networking/HTTP.swift": 1], in: files)
            }
        }

        /// Every call of a text that begins with `opening`, up to its closing
        /// bracket, so a call over several lines is read whole.
        static func calls(of opening: String, in code: String) -> [String] {
            var calls: [String] = []
            var rest = code[...]
            while let start = rest.range(of: opening) {
                var depth = 1
                var index = start.upperBound
                while index < code.endIndex, depth > 0 {
                    if code[index] == "(" { depth += 1 } else if code[index] == ")" { depth -= 1 }
                    index = code.index(after: index)
                }
                calls.append(String(code[start.lowerBound..<index]))
                rest = code[index...]
            }
            return calls
        }

        @Test("every upload takes the lane for uploads, which has no short total")
        func everyUploadTakesTheUploadLane() throws {
            let door = try Tree.shared.file("Sources/Networking/HTTP.swift")
            let lane = "fromFile file: URL, lane: Lane = .upload)"
            try Fence.wholeSet(try Tree.shared.sources(), offenders: [
                planted("try await HTTP.upload(for: request,\n    fromFile: body,\n    lane: .api)"),
                door.replacing(lane, with: "fromFile file: URL, lane: Lane = .api)"),
            ]) { files in
                var found = try files.at(door.path).code.contains(lane) ? [] : ["the door uploads on another lane by itself"]
                for file in files {
                    found += Self.calls(of: "HTTP.upload(", in: file.code).filter { $0.contains("lane:") && !$0.contains("lane: .upload") }
                        .map { "\(file.path): \($0)" }
                }
                return found
            }
        }

        /// How the requests with an access in their address go out.
        enum Sending {
            /// From this file, each with a guard that lets the access follow
            /// a redirect only on its own host.
            case onItsOwnHost(String)
            /// From this file, in a session that follows no redirect.
            case nowhereElse(String)
            /// No access of a person: free to follow.
            case noAccess
        }

        /// The files that write an access into an address, how often, why,
        /// and how it goes out. The player and the background downloads
        /// follow a redirect themselves; an address built for them is the
        /// same one and stands under its writer.
        static let addressAccesses: [String: (count: Int, reason: String, sending: Sending)] = [
            "Sources/Models/SubsonicSignIn.swift": (3, "the protocol wants token and salt, or the key, in every address",
                                                    .onItsOwnHost("Sources/Networking/SubsonicClient.swift")),
            "Sources/Networking/JellyfinClient.swift": (1, "the secret of a look at Quick Connect",
                                                        .onItsOwnHost("Sources/Networking/JellyfinClient.swift")),
            "Sources/Networking/NextcloudSignIn.swift": (1, "the word of a sign-in in the browser, written as a form into the body",
                                                         .onItsOwnHost("Sources/Networking/GPodderClient.swift")),
            "Sources/Networking/PinchflatClient.swift": (1, "the server takes its route token only there",
                                                         .onItsOwnHost("Sources/Networking/PinchflatClient.swift")),
            "Sources/Models/ABSSingleSignOn.swift": (2, "the server exchanges the code and its check value from the address",
                                                     .nowhereElse("Sources/ViewModels/AuthViewModel.swift")),
            "Sources/Networking/FreeCatalogClients.swift": (2, "the app's own public id at Jamendo", .noAccess),
            "Sources/Models/MusopenCatalog.swift": (1, "the mark of the next page of a list", .noAccess),
        ]

        /// An item of a query, or a value set into the text of an address,
        /// whose name or value says it is an access.
        static let accessItem = Pattern(#"URLQueryItem\(name: [^\n]*?(?:[Tt]oken|[Ss]ecret|[Pp]assw|[Vv]erifier|[Cc]redential|[Ss]alt|[Aa]pi_?[Kk]ey|client_?[Ii]d|AuthQuery|value: code\b)|[?&][A-Za-z_]+=\\\("#)

        @Test("whoever writes an access into an address stands here with its reason, and each such request leaves its own host on no redirect")
        func anAccessInAnAddressStaysWithItsHost() throws {
            let sources = try Tree.shared.sources()
            let pinchflat = try Tree.shared.file("Sources/Networking/PinchflatClient.swift")
            let subsonic = try Tree.shared.file("Sources/Models/SubsonicSignIn.swift")
            let auth = try Tree.shared.file("Sources/ViewModels/AuthViewModel.swift")
            try Fence.wholeSet(sources, offenders: [
                planted("comps?.setQuery([URLQueryItem(name: \"api_key\", value: key)])"),
                planted("let url = URL(string: \"https://example.org/list?access=\\(value)\")"),
                subsonic.replacing("URLQueryItem(name: \"apiKey\", value: secret)", with: "nothing"),
                pinchflat.appending("let answer = try await HTTP.data(for: request, lane: .api)"),
                auth.replacing("let flow = HTTP.SignInFlow()", with: "let flow = HTTP.SignInFlow(followsRedirects: true)"),
            ]) { files in
                var counts: [String: Int] = [:]
                for file in files {
                    let count = Self.accessItem.matches(in: file.code).count
                    if count > 0 { counts[file.path] = count }
                }
                var found = StockDrift.findings(counts: counts, stock: Self.addressAccesses.mapValues(\.count))
                for access in Self.addressAccesses.values {
                    switch access.sending {
                    case .noAccess: break
                    case .nowhereElse(let path):
                        if try !files.at(path).code.contains("HTTP.SignInFlow()") { found.append("\(path) follows redirects") }
                    case .onItsOwnHost(let path):
                        let code = try files.at(path).code
                        let asks = ["HTTP.data(", "RequestRetryPolicy.fetch("].flatMap { Self.calls(of: $0, in: code) }
                        let guards = Self.calls(of: "RedirectGuard { SignInReach.mayCarry(own: ", in: code).count
                        found += asks.filter { !$0.contains("redirects: redirects") }.map { "\(path) without a guard: \($0)" }
                        if asks.isEmpty || guards != asks.count { found.append("\(path): \(asks.count) requests, \(guards) guards") }
                    }
                }
                return found
            }
        }

        /// The three files that send for the app: the HTTP door, the retry
        /// policy that foreign services are asked through, and the
        /// background downloads.
        /// STOCK WITHOUT SINGLE REASONS: each of the three prepares its
        /// requests in one place.
        static let ways: [String: Int] = ["Sources/Networking/HTTP.swift": 1, "Sources/Networking/Retry.swift": 1,
                                          "Sources/Networking/FileDownloader.swift": 1]

        @Test("the headers of a server are set by the three ways out and nowhere else")
        func threeWaysSetTheHeaders() throws {
            let retry = try Tree.shared.file("Sources/Networking/Retry.swift")
            try Fence.wholeSet(try Tree.shared.sources(), offenders: [
                planted("ServerHeaders.apply(to: &request)"),
                retry.replacing("ServerHeaders.apply(to: &request)", with: "_ = request"),
            ]) { files in places(of: "ServerHeaders.apply(", stock: Self.ways, in: files) }
        }

        /// The calls of the HTTP door that ask a session, each up to the end
        /// of its guard.
        static let ask = Pattern(#"\b(?:data|bytes|download|upload)\(for: (?:prepared|asked)\b[^\n]*(?:\n\s+delegate:[^\n]*)?"#)
        /// What stands in the door how often beside the guard of each
        /// request: the socket takes its guard as its delegate, and each way
        /// asks first whether the headers of the server were readable.
        static let door = [
            (passage: "delegate: ", count: 6),
            (passage: "try ServerHeaders.admit(", count: 7),
            (passage: "task.delegate = redirects", count: 1),
            (passage: "redirects: RedirectGuard = .following()", count: 1),
        ]

        @Test("every way of the HTTP door, the socket too, has a redirect guard and asks whether the headers were readable, so a redirect leaves them behind")
        func everyRequestHasARedirectGuard() throws {
            let door = try Tree.shared.file("Sources/Networking/HTTP.swift")
            let guarded = ["RedirectGuard.following()", "redirects ?? RedirectGuard.following()",
                           "followsRedirects ? RedirectGuard.sameHost(as: prepared.url) : RedirectGuard.followingNone()"]
            Fence.eachFile([door], offenders: [
                door.replacing("delegate: RedirectGuard.following()", with: "delegate: nil"),
                door.appending("let answer = try await session(lane).data(for: prepared)"),
            ] + Self.door.map { door.replacing($0.passage, with: "gone(") }) { file in
                Self.ask.matches(in: file.code).map { $0[0] }.filter { ask in !guarded.contains { ask.contains("delegate: \($0)") } }
                    + Self.door.filter { file.count(of: $0.passage) != $0.count }
                    .map { "\($0.passage) \(file.count(of: $0.passage)) times, not \($0.count)" }
            }
        }

        @Test("one place gives a stream header lines: the one behind the plan of the track")
        func onePlaceGivesAStreamHeaders() throws {
            try Fence.wholeSet(try Tree.shared.sources(), offenders: [
                planted("AVURLAsset(url: url, options: [\"AVURLAssetHTTPHeaderFieldsKey\": headers])"),
            ]) { files in
                places(of: "AVURLAssetHTTPHeaderFieldsKey", stock: ["Sources/ViewModels/PlayerViewModel.swift": 1], in: files)
            }
        }

        /// Where a title's queue and its plans are asked for: the queue at
        /// the load, at a jump and at the one rebuild after a failure, the
        /// wait for a plan and the asks ahead at one place each. A plan is
        /// let go for an access that changed and for the stream that failed.
        /// STOCK WITHOUT SINGLE REASONS: every site stands in the player
        /// model, for the places named above.
        static let planCalls: [String: Int] = ["buildQueue(startingAtTrackIndex:": 3, "planner.plan(": 1, ".planAhead(": 1, ".forget(": 2]

        @Test("a queue is built at the load, a jump and the one rebuild, one place each waits for a plan and asks ahead, and two let a plan go")
        func theQueueAndItsPlansHaveTheirPlaces() throws {
            let model = try Tree.shared.file("Sources/ViewModels/PlayerViewModel.swift")
            let calls = Self.planCalls.keys.sorted()
            Fence.stock(try Tree.shared.files(in: ["Sources/ViewModels"]), keyed: Self.planCalls,
                        offenders: calls.map { model.appending("\n        \($0)index)") }) { file in
                var counts: [String: Int] = [:]
                for call in calls {
                    // Other models forget things of their own.
                    if call == ".forget(", !file.name.hasPrefix("PlayerViewModel") { continue }
                    counts[call] = file.count(of: call)
                }
                return counts
            }
        }

        @Test("a source hands a stream no header but Authorization")
        func aSourceSetsOnlyAuthorization() throws {
            /// The names a file writes into the headers of its streams.
            func names(in file: TreeFile) -> [String] {
                var names: [String] = []
                var rest = file.code[...]
                while let start = rest.range(of: "var streamAuthHeaders: [String: String] {") {
                    let after = rest[start.upperBound...]
                    let end = after.range(of: "\n    }")?.lowerBound ?? after.endIndex
                    names += after[..<end].matches(of: #/"([A-Za-z-]+)":/#).map { String($0.output.1) }
                    rest = after[end...]
                }
                return names
            }
            let own = "var streamAuthHeaders: [String: String] {\n        [\"X-Emby-Token\": token]\n    }"
            Fence.eachFile(try Tree.shared.sources(), offenders: [planted(own)]) { file in
                names(in: file).filter { $0 != "Authorization" }
            }
        }

        /// A function or computed property with its body, read to its
        /// matching brace.
        static func declarations(in text: String) -> [(name: String, body: String)] {
            var found: [(name: String, body: String)] = []
            for keyword in ["func ", "var "] {
                var search = text.startIndex
                while let head = text.range(of: keyword, range: search..<text.endIndex) {
                    search = head.upperBound
                    let rest = text[head.upperBound...]
                    let name = String(rest.prefix { $0.isLetter || $0.isNumber || $0 == "_" })
                    guard let open = rest.firstIndex(of: "{") else { break }
                    // A property without a body of its own ends on its line.
                    if keyword == "var ", let newline = rest.firstIndex(of: "\n"), newline < open { continue }
                    var depth = 0
                    var index = open
                    while index < text.endIndex {
                        if text[index] == "{" { depth += 1 }
                        if text[index] == "}" { depth -= 1 }
                        if depth == 0 { break }
                        index = text.index(after: index)
                    }
                    guard index < text.endIndex else { break }
                    found.append((name, String(text[open...index])))
                }
            }
            return found
        }

        @Test("the access of the account becomes a header only where the consent to a plain address is asked")
        func theAccessAsksTheConsent() throws {
            // In the client and its extensions these values are the
            // account's; the header of the renewal token is it everywhere.
            let inTheClient = ["setValue(authorization,", "setValue(renewed,", "\"Authorization\": authorization"]
            let anywhere = ["\"x-refresh-token\""]
            func silent(in file: TreeFile) -> (sites: Int, silent: [String]) {
                let isClient = file.name == "APIClient.swift" || file.code.contains("extension APIClient")
                let sites = Self.declarations(in: file.code).filter { declaration in
                    (anywhere + (isClient ? inTheClient : [])).contains { declaration.body.contains($0) }
                }
                return (sites.count, sites.filter {
                    !$0.body.contains("CleartextConsent.mayReach(") && !$0.body.contains("perform(")
                }.map(\.name))
            }
            let files = try Tree.shared.sources()
            #expect(files.map { silent(in: $0).sites }.reduce(0, +) >= 8, "the fence sees too few places")
            Fence.eachFile(files, offenders: [
                planted("func renew() {\n    request.setValue(token, forHTTPHeaderField: \"x-refresh-token\")\n}"),
                planted("extension APIClient {\n    func ask() {\n        request.setValue(authorization, forHTTPHeaderField: \"Authorization\")\n    }\n}"),
            ]) { silent(in: $0).silent }
        }
    }

    /// Keys, codecs and paths that stand once, so no second reader or
    /// writer goes its own way.
    @Suite struct OneOwnerFenceTests {
        @Test("the renewal token is read and written only by its door")
        func theRenewalTokenHasOneDoor() throws {
            let homes: Set = ["Sources/Networking/KeychainStore.swift", "Sources/Networking/TokenRenewal.swift"]
            try Fence.wholeSet(try Tree.shared.sources(), offenders: [
                planted("KeychainStore.read(forKey: KeychainKey.apiRefreshToken)"),
                planted("KeychainStore.read(forKey: \"apiRefreshToken\")"),
            ]) { files in
                let users = Set(files.filter { $0.code.contains("apiRefreshToken") }.map(\.path))
                return users == homes ? [] : users.symmetricDifference(homes).sorted()
            }
        }

        @Test("a row of a carrier is read by the one codec, and one place follows a carrier")
        func oneCodecAndOneFollow() throws {
            let codec = "Data(base64Encoded: row[", follow = "CarrierWay.mustChange("
            try Fence.wholeSet(try Tree.shared.sources(), offenders: [
                planted("let payload = \(codec)1])"), planted("guard \(follow)holdsService: true) else { return }"),
            ]) { files in
                places(of: codec, stock: ["Sources/Networking/CarrierRowCodec.swift": 1], in: files)
                    + places(of: follow, stock: ["Sources/Networking/CarrierFollow.swift": 1], in: files)
            }
        }

        @Test("the playlists and the choices take the shared path of the carriers, none has a path of its own")
        func thePlaylistsAndChoicesShareThePath() throws {
            let own = ["Playlists", "Choices"].flatMap { kind in ["flush", "send", "take"].map { "func \($0)\(kind)(" } }
            let carriers = try Tree.shared.file("Sources/Networking/MaerSyncCarriers.swift")
            Fence.eachFile([carriers], offenders: own.map { carriers.appending("\($0)) {}") }) { file in
                own.filter { file.code.contains($0) }
            }
        }

        @Test("no way of gpodder keeps from the family what it applies here")
        func gpodderNotesEveryChange() throws {
            let files = try Tree.shared.sources().filter { $0.path.contains("/GPodder") }
            Fence.eachFile(files, offenders: [
                TreeFile(path: "Sources/Networking/GPodderPlanted.swift", text: "subs.unsubscribe(id: show.id, notesCloud: false)"),
            ]) { file in file.code.contains("notesCloud: false") ? ["a change here is not noted to the family"] : [] }
        }

        @Test("the placeholder before the first sign-in is spelled once")
        func thePlaceholderIsSpelledOnce() throws {
            let address = "\"https://example.invalid\""
            try Fence.wholeSet(try Tree.shared.sources(), offenders: [planted("let url = URL(string: \(address))")]) { files in
                places(of: address, stock: ["Sources/Models/ServerAddressSwitch.swift": 1,
                                            // The book server of the seeded test data, never a sign-in.
                                            "Sources/UITestSeed.swift": 1], in: files)
            }
        }

        @Test("a failed question for the progress is never answered with an empty map, wherever it is asked")
        func aFailureEmptiesNoProgress() throws {
            let forms = ["fetchAllProgress())??[:]", "progressTask)??[:]"]
            Fence.eachFile(try Tree.shared.sources(), offenders: [
                planted("let progress = (try? await provider.fetchAllProgress()) ?? [:]"),
                planted("let progress = (try? await progressTask)\n    ?? [:]"),
            ]) { file in
                let dense = String(file.code.filter { !$0.isWhitespace })
                return forms.filter { dense.contains($0) }
            }
        }
    }
}
