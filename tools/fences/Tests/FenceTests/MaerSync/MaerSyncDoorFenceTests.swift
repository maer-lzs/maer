// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// The Mär sync service is a carrier behind the seams, not beside them:
    /// its addresses and its header come from one file, the runners and the
    /// rules never name it, and its session is reached only by the carriers
    /// and the factories.
    @Suite struct MaerSyncDoorFenceTests {
        static let client = "Sources/Networking/MaerSyncClient.swift"
        static let carriers = "Sources/Networking/MaerSyncCarriers.swift"

        /// The service's own path words. Other services have a `/v1/` of
        /// their own, so the fence asks for the words only this one uses.
        static let pathWords = ["v1/doc", "v1/changes", "v1/token", "v1/health"]

        @Test("the paths of the service arise in one file, and only it puts the token on a request")
        func addressesLiveInOneFile() throws {
            let files = try Tree.shared.sources()
            Fence.wholeSet(files, offenders: Self.pathWords.map { TreeFile(path: "Sources/X.swift", text: "let path = \"\($0)\"") } + [
                TreeFile(path: "Sources/X.swift", text: "request.setValue(MaerSyncHeaders.authorization(access))"),
                TreeFile(path: Self.client, text: "let nothing = 0"),
            ]) { files in
                let paths = files.filter { file in Self.pathWords.contains { file.code.contains($0) } }.map(\.path)
                let tokens = files.filter { $0.code.contains("MaerSyncHeaders.authorization(") }.map(\.path)
                return (paths == [Self.client] ? [] : ["the paths are built in \(paths)"])
                    + (tokens == [Self.client] ? [] : ["the header is put on in \(tokens)"])
            }
        }

        @Test("the token is laid open into a header in one place; the tunnel's requests and the socket's first frame both take it from there")
        func theTokenHasOneHeaderDoor() throws {
            let client = try Tree.shared.file(Self.client)
            Fence.eachFile([client], offenders: [
                client.appending("\nrequest.setValue(\"Bearer \\(access.token.reveal())\", forHTTPHeaderField: \"Authorization\")"),
                client.replacing("headers: MaerSyncHeaders.authorization(access)", with: "headers: [:]"),
            ]) { file in
                func count(_ token: String) -> Int { file.code.components(separatedBy: token).count - 1 }
                return (count("access.token.reveal()") == 1 ? [] : ["the token is laid open \(count("access.token.reveal()")) times"])
                    + (count("MaerSyncHeaders.authorization(access)") == 2 ? [] : ["the header door is used \(count("MaerSyncHeaders.authorization(access)")) times"])
            }
        }

        /// The files with the rules and the runners of the pot and the claim.
        static let blind = ["PodcastCloudSync.swift", "PlaybackClaimSync.swift", "PlaybackClaim.swift", "PlayerViewModel+Sync.swift"]

        @Test("the runners and the rules do not know the service")
        func runnersAndRulesAreBlind() throws {
            let files = try Tree.shared.sources().filter { Self.blind.contains($0.name) }
            #expect(files.count == Self.blind.count, "a blind file is gone: \(files.map(\.name))")
            Fence.eachFile(files, offenders: [
                TreeFile(path: "Sources/Networking/PodcastCloudSync.swift", text: "if carrier is MaerSyncStandCarrier {"),
            ]) { $0.code.contains("MaerSync") ? ["names the service beside the seam"] : [] }
        }

        /// Where the session may be named, and in how many lines.
        static let sessionStock: [String: (count: Int, reason: String)] = [
            "MaerSyncStandingReader.swift": (1, "the one reader of the standing takes the session it reads, the app's by default"),
            "AppHousekeeping.swift": (1, "the return to the app asks the session it is handed again, the app's by default"),
            "MaerSyncCarriers.swift": (17, "the session, its document families, the five carriers on it and the factory that builds the one"),
            "FeedAuthSync.swift": (3, "the runner of the feed logins holds the session itself: this class has one transport and must never get a second"),
        ]

        @Test("the session is named only by the carriers and the factories")
        func theSessionIsNamedOnlyBehindTheSeam() throws {
            Fence.wholeSet(try Tree.shared.sources(), offenders: [
                TreeFile(path: "Sources/X.swift", text: "let session: MaerSyncSession? = nil"),
                TreeFile(path: "Sources/Networking/FeedAuthSync.swift", text: ""),
            ]) { files in
                var found: [String: Int] = [:]
                for file in files {
                    let count = file.codeLines.filter { $0.contains("MaerSyncSession") }.count
                    if count > 0 { found[file.name, default: 0] += count }
                }
                return found == Self.sessionStock.mapValues(\.count) ? [] : ["the session is named in \(found.sorted { $0.key < $1.key })"]
            }
        }

        @Test("which account is held is read from the stored access only where the session is built and where a changed key is accepted")
        func theRunnersAskTheSession() throws {
            let files = try Tree.shared.sources()
            Fence.wholeSet(files, offenders: [
                TreeFile(path: "Sources/Networking/AccessFollowers.swift", text: "static var identity: String? { MaerSyncIdentity.stored()?.scope }"),
            ]) { files in
                let readers = files.filter { $0.code.contains("MaerSyncIdentity.stored()") }.map(\.name).sorted()
                let asks = files.contains { $0.name == "AccessFollowers.swift" && $0.code.contains("MaerSyncCarriers.session.identity") }
                return (readers == ["MaerSyncCarriers.swift", "MaerSyncSignIn.swift"] ? [] : ["the account is read in \(readers)"])
                    + (asks ? [] : ["the runners do not ask the session"])
            }
        }

        /// The class of the door in the client's file, and what stands
        /// before it: the translation of the answers.
        static func door(in file: TreeFile) -> (translation: String, door: String)? {
            guard let start = file.code.range(of: "final class MaerSyncHTTP"),
                  let end = file.code.range(of: "final class MaerSyncSocket") else { return nil }
            return (String(file.code[..<start.lowerBound]), String(file.code[start.upperBound..<end.lowerBound]))
        }

        @Test("the door compares no status: every way hands its answer to the one translation")
        func theDoorComparesNoStatus() throws {
            let client = try Tree.shared.file(Self.client)
            Fence.eachFile([client], offenders: [
                client.replacing("return response?.statusCode", with: "return response?.statusCode == 200 ? 200 : nil"),
                client.replacing("try MaerSyncAnswer.listing(", with: "try ownListing("),
                client.replacing("final class MaerSyncSocket", with: "switch response.statusCode { case 412: break }\nfinal class MaerSyncSocket"),
                client.replacing("case 412", with: "case 599"),
            ]) { file in
                guard let (translation, door) = Self.door(in: file) else { return ["the door is not found"] }
                var findings: [String] = []
                if door.contains("switch response") || door.contains("statusCode ==") || door.contains(#/case [0-9]{3}/#) {
                    findings.append("the door compares a status")
                }
                for way in ["document(", "written(", "listing(", "token(", "serviceKey(", "salt(", "password("]
                where !door.contains("MaerSyncAnswer.\(way)") { findings.append("\(way) is not handed to the translation") }
                for status in ["200", "401", "404", "409", "412", "503"] where !translation.contains("case \(status)") {
                    findings.append("\(status) is translated nowhere")
                }
                return findings
            }
        }

        @Test("the feed key has one account name, in the store that never names the iCloud keychain")
        func theFeedKeyStaysOnThisDevice() throws {
            let files = try Tree.shared.sources()
            let store = try files.at("Sources/Networking/FeedKeyStore.swift")
            try Fence.wholeSet(files, offenders: [
                TreeFile(path: "Sources/X.swift", text: "KeychainStore.save(feed, forKey: \"maerSyncFeed:host\")"),
                store.appending("\nKeychainStore.save(feed, forKey: account, synchronizable: true)"),
            ]) { files in
                let holders = files.filter { $0.code.contains("maerSyncFeed:") }.map(\.name)
                return (holders == ["FeedKeyStore.swift"] ? [] : ["the feed key is named in \(holders)"])
                    + (try files.at("Sources/Networking/FeedKeyStore.swift").code.contains("synchronizable") ? ["the store names the iCloud keychain"] : [])
            }
        }

        /// The service whose known servers each address field offers, by the
        /// id of the field. The address of a feed has none.
        static let services = ["setup-url": ".audiobookshelf", "pinchflat-url": ".pinchflat", "gpodder-url": ".gpodder",
                               "jellyfin-url": ".jellyfin", "subsonic-url": ".subsonic", "maer-sync-url": ".maerSync"]

        @Test("every address field of a server offers the known servers of its own service; only a feed's address has none")
        func everyServerFieldNamesItsService() throws {
            let files = try Tree.shared.sources()
            try Fence.eachFile(files, offenders: [
                TreeFile(path: "Sources/X.swift", text: "CredentialField.serverURL(\"Server URL\", text: $url, id: \"x-url\", service: .gpodder)"),
                TreeFile(path: "Sources/X.swift", text: "CredentialField.serverURL(\"Server URL\", text: $url, id: \"gpodder-url\")"),
                files.at("Sources/Views/MaerSyncSettingsView.swift").replacing("service: .maerSync", with: "service: .subsonic"),
            ]) { file in
                file.squeezed.components(separatedBy: "CredentialField.serverURL(").dropFirst().compactMap { rest -> String? in
                    let call = rest.prefix(240)
                    let own = call.components(separatedBy: "CredentialField.").first ?? ""
                    guard let id = own.firstMatch(of: #/id: "([^"]*)"/#).map({ String($0.output.1) }) else {
                        return "an address field without an id: \(own.prefix(80))"
                    }
                    if id == "feed-url" { return nil }
                    guard let service = Self.services[id] else { return "an address field nobody knows: \(id)" }
                    return own.firstMatch(of: #/service: (\.[A-Za-z]+)/#).map({ String($0.output.1) }) == service
                        ? nil : "\(id) does not offer the servers of \(service)"
                }
            }
        }

        /// The runners that travel, by the call that starts each.
        static let starts = ["PodcastCloudSync.shared.start()", "ListeningStatsStore.shared.start()", "MaerPlaylistCloudSync.shared.start()",
                             "UserChoiceCloudSync.shared.start()", "PlaybackClaimSync.shared.start()", "FeedAuthSync.shared.startIfConfigured("]

        /// The code from `head` to the end of its member; empty when it is gone.
        static func member(_ head: String, in code: String) -> Substring {
            guard let start = code.range(of: head) else { return "" }
            let rest = code[start.upperBound...]
            return rest[..<(rest.range(of: "\n    }\n")?.lowerBound ?? rest.endIndex)]
        }

        @Test("the start of the app and the switch both start every runner, and the app's start repeats a marked sign-out")
        func bothStartSitesStartEveryRunner() throws {
            let files = try Tree.shared.sources()
            let settings = try files.at("Sources/Views/SettingsView.swift")
            let household = try files.at("Sources/ViewModels/AppHousekeeping.swift")
            let app = try files.at("Sources/MaerApp.swift")
            try Fence.wholeSet(files, offenders: Self.starts.map { settings.replacing($0, with: "") }
                + Self.starts.dropFirst().map { household.replacing($0, with: "") }
                + [app.replacing("MaerSyncSignIn.repeatSignOutAtStart()", with: "")]) { files in
                var findings: [String] = []
                let settings = Self.member(".onChange(of: podcastICloudSync)", in: try files.at("Sources/Views/SettingsView.swift").code)
                let household = Self.member("static func startServices()", in: try files.at("Sources/ViewModels/AppHousekeeping.swift").code)
                for start in Self.starts {
                    if !settings.contains(start) { findings.append("the switch does not call \(start)") }
                    // The household starts the pot through its parameter.
                    if start != Self.starts[0], !household.contains(start) { findings.append("the start does not call \(start)") }
                }
                if !household.contains("pot.start()") { findings.append("the start does not start the pot") }
                if !(try files.at("Sources/MaerApp.swift").code.contains("MaerSyncSignIn.repeatSignOutAtStart()")) {
                    findings.append("no start repeats the sign-out")
                }
                return findings
            }
        }
    }

    /// What the session of the service does at every one of its places.
    @Suite struct MaerSyncSessionFenceTests {
        static let carriers = "Sources/Networking/MaerSyncCarriers.swift"

        /// The names of the ways a failure is noted under.
        static func notedWays(in code: String) -> [String] {
            code.matches(of: #/note\(error, on: ("[^"]*")/#).map { String($0.output.1) }
        }

        @Test("every way that notes a failure records its answer under the same name")
        func everyWayRecordsItsAnswer() throws {
            let file = try Tree.shared.file(Self.carriers)
            #expect(Self.notedWays(in: file.code).count == 9, "\(Self.notedWays(in: file.code))")
            Fence.eachFile([file], offenders: [
                file.replacing("answered(on: \"stands write\")", with: ""),
                TreeFile(path: Self.carriers, text: "note(error, on: \"new way\", by: caller)"),
            ]) { file in
                Self.notedWays(in: file.code).filter { !file.code.contains("answered(on: \($0))") }.map { "\($0) records no answer" }
            }
        }

        @Test("a write refused as stale takes its way back whether or not the read reports a foreign change")
        func noWritePathHangsItsRetryOnAReportedForeignChange() throws {
            let file = try Tree.shared.file(Self.carriers)
            let branches = file.code.components(separatedBy: "case .stale").count - 1
            #expect(branches >= 3, "the write paths are not found: \(branches)")
            Fence.eachFile([file], offenders: [
                TreeFile(path: Self.carriers, text: "case .stale(let current):\nif await takeWhole(family, by: caller) { family.onChange?() }\ncase .refused(let reason):"),
            ]) { file in
                file.code.components(separatedBy: "case .stale").dropFirst().compactMap { rest in
                    let branch = rest.components(separatedBy: "case .refused").first ?? rest
                    return branch.contains("if await take") ? "a stale write is repeated only after a reported change: \(branch.prefix(80))" : nil
                }
            }
        }

        /// How often each loop clears the body it sent: both after the write,
        /// the one per device on a refusal as well. A stale answer clears nothing.
        /// STOCK WITHOUT SINGLE REASONS: the sentence above covers both loops.
        static let loops: [String: Int] = ["private func sendWhole(": 1, "private func send(_ family:": 2]

        @Test("the write loops clear only the body they sent, so a newer one queued meanwhile stays")
        func onlyTheSentBodyIsCleared() throws {
            let file = try Tree.shared.file(Self.carriers)
            Fence.eachFile([file], offenders: [
                file.replacing("if family.pending == body { family.pending = nil }", with: "family.pending = nil"),
                file.replacing("if !resting {\n                        if family.pending == body { family.pending = nil }", with: "if !resting {"),
                TreeFile(path: Self.carriers, text: "private func sendAll("),
            ]) { file in
                var guarded: [String: Int] = [:]
                var bare: [String] = []
                for head in Self.loops.keys.sorted() {
                    guard let start = file.code.range(of: head) else { continue }
                    let rest = file.code[start.upperBound...]
                    let body = rest[..<(rest.range(of: "\n    private func ")?.lowerBound ?? rest.endIndex)]
                    for line in body.split(separator: "\n") where line.contains("pending = nil") {
                        if line.contains("if family.pending == body {") {
                            guarded[head, default: 0] += 1
                        } else {
                            bare.append("\(head) clears without asking:\(line)")
                        }
                    }
                }
                return StockDrift.findings(counts: guarded, stock: Self.loops) + bare
            }
        }

        @Test("reading and writing the rests is never silent: no try? between them, and a record that is not written has its line")
        func theRestsAreNotWrittenInSilence() throws {
            let file = try Tree.shared.file(Self.carriers)
            Fence.eachFile([file], offenders: [
                file.replacing("rests not written", with: "rests"),
                file.replacing("defaults.set(try MaerSyncRestRecord.encode", with: "defaults.set(try? MaerSyncRestRecord.encode"),
            ]) { file in
                guard let start = file.code.range(of: "private func loadRests()"),
                      let end = file.code[start.upperBound...].range(of: "private func showRest()") else {
                    return ["the reading and writing of the rests are gone"]
                }
                let body = file.code[start.lowerBound..<end.lowerBound]
                return (body.contains("try?") ? ["the rests are read or written through a silent try?"] : [])
                    + (body.contains("rests not written") ? [] : ["rests that are not written have no line in the log"])
            }
        }

        /// Every `await transport.` that does not ask `stillAsked(` on the way
        /// its answer arrives. Taken in a `do` block, that way is the rest of
        /// the block after the call (up to six lines) and the first non-empty
        /// line after its `catch` block, never the catch itself. Otherwise it
        /// is the next six lines, up to the next such call.
        static func answersWithoutCheck(in code: String) -> Int {
            let lines = code.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            let calls = lines.indices.filter { lines[$0].contains("await transport.") }
            return calls.enumerated().filter { index, call in
                let asks: (Range<Int>) -> Bool = { range in lines[range].contains { $0.contains("stillAsked(") } }
                if let way = Self.wayInDoBlock(lines, call: call) {
                    let inBlock = asks(call..<min(way.catchLine, call + 7))
                    let afterBlock = way.after.map { lines[$0].contains("stillAsked(") } ?? false
                    return !(inBlock || afterBlock)
                }
                let end = min(index + 1 < calls.count ? calls[index + 1] : lines.count, call + 7)
                return !asks(call..<end)
            }.count
        }

        /// For a call taken in a `do` block: the line of its `catch`, and the
        /// first non-empty line after the catch block, if there is one; nil
        /// for a call whose block closes without a catch.
        static func wayInDoBlock(_ lines: [String], call: Int) -> (catchLine: Int, after: Int?)? {
            let net: (String) -> Int = { line in line.filter { $0 == "{" }.count - line.filter { $0 == "}" }.count }
            var depth = 0
            var index = call + 1
            var catchLine: Int?
            while index < lines.count, catchLine == nil, depth >= 0 {
                let line = lines[index].trimmingCharacters(in: .whitespaces)
                if depth == 0, line.hasPrefix("} catch") {
                    catchLine = index
                } else {
                    depth += net(line)
                    index += 1
                }
            }
            if let catchLine {
                var catchDepth = 1
                var next = catchLine + 1
                while next < lines.count, catchDepth > 0 {
                    catchDepth += net(lines[next])
                    next += 1
                }
                while next < lines.count, lines[next].trimmingCharacters(in: .whitespaces).isEmpty { next += 1 }
                return (catchLine, next < lines.count ? next : nil)
            }
            return nil
        }

        @Test("every answer of the service is followed by the question whether it still belongs to the account, also what the line says")
        func everyAnswerAsksForItsAccount() throws {
            let file = try Tree.shared.file(Self.carriers)
            #expect(file.code.components(separatedBy: "await transport.").count - 1 == 10, "the answers of the service are not the ten")
            let caught = "do {\n    fetched = try await transport.fetch(kind: k)\n} catch {\n    guard stillAsked(g, \"x\", by: c) else { return false }\n    return false\n}"
            Fence.eachFile([file], offenders: [
                file.appending("\nlet a = try await transport.fetch(kind: k)\nstands = a"),
                // The question in the catch does not stand for the way after the block.
                file.appending("\n\(caught)\nanswered(on: \"x\")"),
                file.replacing("self.stillAsked(generation, \"announcement\"", with: "self.isAsked(\"announcement\""),
                file.replacing("self.stillAsked(generation, \"socket close\"", with: "self.isAsked(\"socket close\""),
            ]) { file in
                let unasked = Self.answersWithoutCheck(in: file.code)
                return (unasked == 0 ? [] : ["\(unasked) answers act without asking for their account"])
                    + ["announcement", "socket close"].filter { !file.code.contains("self.stillAsked(generation, \"\($0)\"") }
                        .map { "\($0) acts without asking for its account" }
            }
            #expect(Self.answersWithoutCheck(in: caught + "\n\nguard stillAsked(g, \"x\", by: c) else { return }\nanswered(on: \"x\")") == 0)
            #expect(Self.answersWithoutCheck(in: "let a = try await transport.fetch(kind: k)\nguard stillAsked(g, \"x\", by: c) else { return }") == 0)
        }

        @Test("the history of the line lives in one value, which a change of account replaces whole")
        func theSwitchResetsTheWholeLine() throws {
            let file = try Tree.shared.file(Self.carriers)
            Fence.eachFile([file], offenders: [
                file.replacing("        lineHistory = LineHistory()\n", with: ""),
                file.appending("\n    private var openFailures = 0"),
            ]) { file in
                guard let start = file.code.range(of: "private func switchIdentity(") else { return ["the switch is not found"] }
                let body = String(file.code[start.upperBound...]).components(separatedBy: "\n    }\n").first ?? ""
                var findings = body.contains("lineHistory = LineHistory()") ? [] : ["the switch keeps the old line's history"]
                for field in ["openFailures", "lastOpenAttempt", "waitSaidAt", "failedPaths"] {
                    let stored = file.codeLines.contains { line in
                        let line = line.trimmingCharacters(in: .whitespaces)
                        return line.hasPrefix("private") && line.contains("var \(field)") && !line.contains("{")
                    }
                    if stored { findings.append("\(field) is stored beside the history") }
                }
                return findings
            }
        }

        @Test("the session keeps no clock of its own, and every end of the socket names its cause")
        func noClockAndEveryEndNamesItsCause() throws {
            let files = try Tree.shared.sources()
            let session = try files.at(Self.carriers)
            try Fence.wholeSet(files, offenders: ["Timer.scheduledTimer(", "try await Task.sleep(for: .seconds(5))", "queue.asyncAfter(", "DispatchQueue.main"].map {
                session.appending("\n\($0)")
            } + [session.replacing("MAERSYNC socket dropped cause=", with: "MAERSYNC socket dropped")]) { files in
                let session = try files.at(Self.carriers).code
                let socket = try files.at("Sources/Networking/MaerSyncClient.swift").code
                return ["Timer", "Task.sleep", "asyncAfter", "DispatchQueue"].filter { session.contains($0) }.map { "the session keeps a clock: \($0)" }
                    + (session.contains("MAERSYNC socket dropped cause=") ? [] : ["a dropped socket names no cause"])
                    + (socket.contains("cause=\\(MaerSyncLiveness.Cause.closed.rawValue") ? [] : ["a closed socket names no cause"])
            }
        }
    }

    /// The sentences of the service's page, as chosen in German and present
    /// in every other language.
    @Suite struct MaerSyncSentencesFenceTests {
        /// Key and its German text; nil where any wording counts.
        static let sentences: [(key: String, german: String?)] = [
            ("The service has not answered properly since %@.", "Der Dienst antwortet seit %@ nicht richtig."),
            ("The service is not answering properly.", "Der Dienst antwortet nicht richtig."),
            ("No Mär Sync service answers at this address.", "An dieser Adresse antwortet kein Mär-Sync-Dienst."),
            ("The service answered with an error.", nil),
            ("Nothing was lost. This device syncs again once Mär is updated.", "Nichts ist verloren. Dieses Gerät gleicht wieder ab, sobald Mär aktualisiert ist."),
            ("The service refused a write on %@.", "Der Dienst hat am %@ ein Schreiben abgelehnt."),
            ("The service holds something that cannot be read: %@. Yours stays on this device until another of your devices renews it there.",
             "Beim Dienst liegt etwas, das sich nicht lesen lässt: %@. Dein Stand bleibt auf diesem Gerät, bis ein anderes deiner Geräte ihn dort erneuert."),
        ]

        @Test("every sentence stands in German as chosen, and in Spanish, French and Italian; the old line with the service's reason is gone")
        func theSentencesAreTranslated() throws {
            let catalog = try Tree.shared.file("Sources/Localizable.xcstrings")
            let old = "The service refused a write on %@: %@"
            try Fence.eachFile([catalog], offenders: [
                catalog.replacing("Der Dienst antwortet nicht richtig.", with: "Der Dienst schweigt."),
                TreeFile(path: catalog.path, text: "{\"strings\": {\"\(old)\": {}}}"),
            ]) { file in
                var findings = try StringCatalog.keys(of: file).contains(old) ? ["the old key stands"] : []
                let values = try StringCatalog.values(of: file).filter { $0.part.isEmpty }
                for (key, german) in Self.sentences {
                    func text(_ language: String) -> String { values.first { $0.key == key && $0.language == language }?.text ?? "" }
                    if let german, text("de") != german { findings.append("de of \(key): \(text("de"))") }
                    for language in ["de", "es", "fr", "it"] where text(language).isEmpty || text(language) == key {
                        findings.append("\(language) of \(key) is missing")
                    }
                }
                return findings
            }
        }

        static let page = "Sources/Views/MaerSyncSettingsView.swift"

        /// How often the page asks each function that says a sentence.
        /// STOCK WITHOUT SINGLE REASONS: each entry is the count of the places that show the sentence.
        static let asked: [String: Int] = [
            "MaerSyncPaths.badAddressSentence(for:": 2,
            "MaerSyncSignIn.sentence(answeredWithError: status)": 2,
            "MaerSyncSignIn.sentenceForUnreadableAnswer()": 2,
            "MaerSyncSignIn.sentence(failingWith: status, since: since)": 1,
            "Text(refusal.sentence)": 1,
            "if signedIn, syncAcrossDevices, let heldLine {": 1,
            "Text(heldLine)": 1,
            "if offersANewStart {": 1,
            "Button(\"Start Over with This Device\", role: .destructive) { asksToStartOver = true }": 1,
            "Button(\"Start Over with This Device\", role: .destructive) { startOver() }": 1,
            "Text(verbatim: heldLine)": 1,
            "session.startAnew(by: \"page\")": 1,
            "Text((refusalWaits ? MaerSyncRefusalFooter.waitsForUpdate : .triesAgain).sentence)": 1,
            "failing: failing)": 1,
        ]

        /// The sentences those functions say, by their beginning, and the
        /// file that says each.
        static let homes: [String: String] = [
            "\"The service has not answered properly since": "MaerSyncSignIn.swift",
            "\"The service answered with an error": "MaerSyncSignIn.swift",
            "\"No Mär Sync service answers": "MaerSyncSignIn.swift",
            "\"The service refused a write on": "MaerSyncClient.swift",
            "\"The service holds something that cannot be read": "MaerSyncCarriers.swift",
            "\"Mär Sync holds data that cannot be read": "MaerSyncCarriers.swift",
            "\"Another device still has data there": "MaerSyncCarriers.swift",
            "\"Nothing was lost. This device syncs again": "MaerSyncClient.swift",
            "\"Nothing was lost: the device keeps": "MaerSyncClient.swift",
        ]

        @Test("the page writes none of these sentences itself: it asks the one function of each, and no view shows the service's own reason")
        func thePageAsksForItsSentences() throws {
            let files = try Tree.shared.sources()
            let page = try files.at(Self.page)
            try Fence.wholeSet(files, offenders: Self.asked.keys.sorted().map { page.replacing($0, with: "") } + [
                page.appending("\nText(\"The service refused a write on \\(refusal.at).\")"),
                page.appending("\nText(refusal.reason)"),
            ]) { files in
                let text = try files.at(Self.page).code
                let asks = Dictionary(uniqueKeysWithValues: Self.asked.keys.map { ($0, text.components(separatedBy: $0).count - 1) })
                var findings = StockDrift.findings(counts: asks, stock: Self.asked)
                for (sentence, home) in Self.homes {
                    let named = files.filter { $0.code.contains(sentence) }.map(\.name)
                    if named != [home] { findings.append("\(sentence) stands in \(named)") }
                }
                if text.contains("refusal.reason") { findings.append("the page shows the service's reason") }
                return findings
            }
        }
    }
}
