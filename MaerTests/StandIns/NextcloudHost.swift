// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Synchronization
@testable import Maer

/// A Nextcloud with the app "GPodder Sync", as one answered when it was
/// measured (Nextcloud 35.0.4, GPodder Sync 3.18.0): the stand written last
/// wins whatever its moment, `since` compares with the moment of listening, a
/// yes does not say that something was kept, and ten refused sign-ins lock
/// everybody out.
nonisolated final class NextcloudHost: Sendable {
    struct Stand: Sendable, Equatable {
        var podcast: String, episode: String
        /// Seconds since 1970.
        var at: Int
        var position: Int, started = 0, total = 1800
    }

    struct State: Sendable {
        var hasApp = true, isDisabled = false
        /// Whether it keeps what it says yes to.
        var keeps = true
        /// Whether `since` narrows the list of the subscriptions; with
        /// SQLite it does not.
        var heedsSince = true
        var refusals = 0
        var taken = "gp-value-7"
        /// The word on each feed and its second.
        var feeds: [String: (isIn: Bool, at: Int)] = [:]
        var stands: [Stand] = []
        /// Holds the answer to the next question for the stands until it is
        /// signalled; what comes after is answered at once.
        var holdsNextStands: DispatchSemaphore?
        /// Every path that holds `part` is sent on to the same path at `to`.
        var sendsOn: (part: String, to: String)?

        // The sign-in in the browser.
        /// How many looks come before the person allows the access.
        var looksBefore = 2
        /// What the server names in place of its own addresses: "login",
        /// "endpoint", "server".
        var names: [String: String] = [:]
        /// Whether a sign-in is under way; an access is handed out once.
        var isAsked = false
        /// The app passwords it made and still takes.
        var issued: Set<String> = []
        var made = 0
    }

    /// The word a sign-in in the browser is looked at with.
    static let word = "look+word/1"

    static let status = #"{"installed":true,"maintenance":false,"needsDbUpgrade":false,"version":"35.0.4.3","versionstring":"35.0.4","edition":"","productname":"Nextcloud","extendedSupport":false}"#
    private static let page = LoopbackServer.Answer(status: 404, headers: [("Content-Type", "text/html; charset=UTF-8")],
                                                    body: Data("<!DOCTYPE html><html><head><title>Nextcloud</title></head></html>".utf8))

    let server: LoopbackServer
    /// The folder of the server its Nextcloud lies in, "" for none.
    let folder: String
    private let state: Box

    private final class Box: Sendable {
        let value: Mutex<State>
        init(_ state: State) { value = Mutex(state) }
    }

    private init(server: LoopbackServer, folder: String, state: Box) {
        self.server = server
        self.folder = folder
        self.state = state
    }

    static func start(folder: String = "", _ first: State = State()) async throws -> NextcloudHost {
        let box = Box(first)
        let server = try await LoopbackServer.start { request in
            let (reply, gate): (LoopbackServer.Answer, DispatchSemaphore?) = box.value.withLock { state in
                let gate = request.method == "GET" && request.path.hasSuffix("/episode_action") ? state.holdsNextStands : nil
                if gate != nil { state.holdsNextStands = nil }
                return (answer(request, folder: folder, state: &state), gate)
            }
            gate?.wait()
            return .answer(reply)
        }
        return NextcloudHost(server: server, folder: folder, state: box)
    }

    func stop() { server.stop() }

    var now: State { state.value.withLock { $0 } }
    func change(_ body: @Sendable (inout State) -> Void) { state.value.withLock { body(&$0) } }
    var feeds: Set<String> { Set(now.feeds.filter(\.value.isIn).keys) }

    /// The sign-in of the case there, with the switch on.
    @MainActor
    func signIn() {
        AppStorageKeys.gpodderServerURLValue = server.url(folder).absoluteString
        AppStorageKeys.gpodderUsernameValue = "anna"
        AppStorageKeys.setGpodderPassword("gp-value-7")
        AppStorageKeys.set(true, for: AppStorageKeys.gpodderEnabled)
    }

    /// The requests in the order they came, without the folder.
    var asked: [String] { server.requests.map { "\($0.method) \($0.path.dropFirst(folder.count))" } }

    static let appPath = "/index.php/apps/gpoddersync/"

    private static func answer(_ request: LoopbackServer.Request, folder: String, state: inout State) -> LoopbackServer.Answer {
        if let on = state.sendsOn, request.path.contains(on.part) { return .redirect(to: on.to + request.target, status: 307) }
        guard request.path.hasPrefix(folder + "/") else { return page }
        let path = String(request.path.dropFirst(folder.count))
        if path == "/status.php" { return .json(status) }
        if let answer = browserAnswer(request, path: path, base: "http://\(request.header("Host") ?? "")\(folder)", state: &state) { return answer }
        if state.isDisabled { return .json(#"{"message":"Account disabled"}"#, status: 401) }
        guard state.hasApp, path.hasPrefix(appPath) else { return page }
        guard state.refusals < 10 else { return .json(#"{"message":"Reached maximum delay"}"#, status: 429) }
        guard ([state.taken] + state.issued).contains(where: { signs(request, $0) }) else {
            state.refusals += 1
            return .json(#"{"message":""}"#, status: 401)
        }
        let second = Int(Date().timeIntervalSince1970), since = request.query("since").flatMap { Int($0) } ?? 0
        var answer: LoopbackServer.Answer
        switch (request.method, path.dropFirst(appPath.count)) {
        case ("GET", "subscriptions"):
            let news = state.feeds.filter { !state.heedsSince || $0.value.at > since }.sorted { $0.key < $1.key }
            answer = .json(text(["add": news.filter(\.value.isIn).map(\.key), "remove": news.filter { !$0.value.isIn }.map(\.key), "timestamp": second]))
        case ("POST", "subscription_change/create"):
            // bearable, because a body that does not read is the case of the missing list
            guard let body = (try? JSONSerialization.jsonObject(with: request.body)) as? [String: Any],
                  let add = body["add"] as? [String], let remove = body["remove"] as? [String] else { return .status(400) }
            if state.keeps {
                for feed in add { state.feeds[feed] = (true, second) }
                for feed in remove { state.feeds[feed] = (false, second) }
            }
            answer = .json(text(["timestamp": second]))
        case ("GET", "episode_action"):
            answer = .json(text(["actions": state.stands.filter { $0.at > since }.map(row), "timestamp": second]))
        case ("POST", "episode_action/create"):
            // bearable, because the app says yes to a body it cannot read
            let rows = (try? JSONSerialization.jsonObject(with: request.body)) as? [[String: Any]] ?? []
            for row in rows {
                guard let moment = (row["timestamp"] as? String).flatMap(seconds) else { return .status(500) }
                guard state.keeps, (row["action"] as? String)?.lowercased() == "play", let podcast = row["podcast"] as? String,
                      let episode = row["episode"] as? String else { continue }
                state.stands.removeAll { $0.episode == episode }
                state.stands.append(Stand(podcast: podcast, episode: episode, at: moment, position: row["position"] as? Int ?? -1,
                                          started: row["started"] as? Int ?? -1, total: row["total"] as? Int ?? -1))
            }
            answer = .json(text(["timestamp": second]))
        default: return page
        }
        answer.headers.append(("Set-Cookie", "nc_session=planted; path=/"))
        return answer
    }

    private static func signs(_ request: LoopbackServer.Request, _ word: String) -> Bool {
        request.header("Authorization") == "Basic \(Data("anna:\(word)".utf8).base64EncodedString())"
    }

    /// The sign-in in the browser and the way an app password goes back; nil
    /// for every other path.
    private static func browserAnswer(_ request: LoopbackServer.Request, path: String, base: String, state: inout State) -> LoopbackServer.Answer? {
        switch (request.method, path) {
        case ("POST", "/index.php/login/v2"):
            state.isAsked = true
            return .json(text(["poll": ["token": word, "endpoint": state.names["endpoint"] ?? base + "/login/v2/poll"],
                               "login": state.names["login"] ?? base + "/login/v2/flow/page-1"]))
        case ("POST", "/login/v2/poll"):
            guard state.isAsked, String(decoding: request.body, as: UTF8.self) == "token=look%2Bword/1" else { return .json("[]", status: 404) }
            guard state.looksBefore == 0 else {
                state.looksBefore -= 1
                return .json("[]", status: 404)
            }
            state.isAsked = false
            state.made += 1
            state.issued.insert("app-\(state.made)")
            return .json(text(["server": state.names["server"] ?? base, "loginName": "anna", "appPassword": "app-\(state.made)"]))
        case ("DELETE", "/ocs/v2.php/core/apppassword"):
            guard request.header("OCS-APIRequest") == "true", let mine = state.issued.first(where: { signs(request, $0) }) else {
                return .json(#"{"message":""}"#, status: 401)
            }
            state.issued.remove(mine)
            return .json(#"{"ocs":{"meta":{"status":"ok","statuscode":200,"message":"OK"},"data":[]}}"#)
        default: return nil
        }
    }

    private static func row(_ stand: Stand) -> [String: Any] {
        ["podcast": stand.podcast, "episode": stand.episode, "timestamp": written(stand.at), "guid": NSNull(),
         "position": stand.position, "started": stand.started, "total": stand.total, "action": "PLAY"]
    }

    private static func text(_ object: [String: Any]) -> String {
        // bearable, because the stand-in builds the object itself and an empty body fails the case
        (try? JSONSerialization.data(withJSONObject: object)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    private static func written(_ second: Int) -> String {
        Date(timeIntervalSince1970: Double(second)).formatted(.iso8601).replacingOccurrences(of: "Z", with: "+00:00")
    }

    /// A moment without a zone counts as UTC.
    private static func seconds(_ moment: String) -> Int? {
        let hasZone = moment.hasSuffix("Z") || moment.dropFirst(19).contains { "+-".contains($0) }
        return ISO8601DateFormatter().date(from: hasZone ? moment : moment + "Z").map { Int($0.timeIntervalSince1970) }
    }
}
#endif
