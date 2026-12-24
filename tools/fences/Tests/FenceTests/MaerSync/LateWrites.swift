// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import TreeReader

/// Reads the writes of a function that stand behind a wait with nobody asked
/// in between whose they are.
///
/// It goes down the text and knows three things of its shape. A `case`
/// begins where its `switch` began, whatever the case above it asked. A
/// question in the condition of an `if` answers for that `if` alone, unless
/// its block leaves. A stamp taken behind a wait names who is signed in by
/// then, so neither a question to it nor a write that carries it counts.
/// To call a function of the same file that writes, waits for nothing and
/// asks nobody is a write too.
///
/// The limit: it knows names, not types. A write behind a helper of another
/// file or behind two of them, and one in a closure handed on, is not seen;
/// what is kept in memory only is not either. A wait in an `if` that returns still counts for
/// what stands below it, and a question in a `do` counts for its `catch`.
/// It knows that somebody asked, not whether the right thing: `ownerEpoch`
/// and `stockTurn` clear a write to a server too, and the question of an
/// `if` clears its `else`. A setter that keeps through a helper, `+=`, and
/// stamps taken in a tuple out of one call or with their type are not seen.
enum LateWrites {
    // MARK: The words

    /// A wait: the person may be another one behind it. A task of its own
    /// begins later than the line that made it.
    static let wait = Pattern(#"\bawait\b|\bTask(?:\.detached)?(?:\([^)\n]*\))? ?\{"#)

    /// The questions whose is it, each asked at once with the write.
    static let question = Pattern(#"\.check\(\)|\.holds\b|\bholds\(|\.hold\(for:|\bisCurrent\(|\.verdict\(|\b(?:stock|account|server|owner|loaded)Turn\b|\bturn ==|== turn\b|\bownerEpoch\b|\b(?:i|\w+I)sLeft\(|\bisOfAnotherAccount\b|\bremembers\(|\bmayLand\(|\bstillHolds\(|\bstillAsked\(|\bsettledOwnerTurn\(|\bMusicAccountSwitch\.generation\b|\bserverLeft\(|\bsignIns\b|\bisHeldOrOwed\(|=== client\b"#)

    /// What says who is signed in at this moment.
    private static let source = #"(?:AccountStamp\.now\(|MusicAccountSwitch\.(?:stored|generation)\b|AccountRound\(|\bAccounts\(|\b(?:queue|sync|SyncQueue\.shared)\.stamp\(|ListeningStore\.ownerEpoch\(|\browsAccount\b|\b(?:[sS]elf\.)?(?:stock|account|server|owner|loaded)Turn\b|\bsignIns\b)"#
    /// A stamp taken: `let account = AccountStamp.now(of: id)`.
    static let taken = Pattern(#"\b(\w+)(?:: [\w.?]+)? = (?:\w+ \?\? )?(?:try )?"# + source)
    /// Several names taken at once: `let (account, turn) = (…, …)`.
    private static let several = Pattern(#"\((\w+(?:, \w+)+)\) = \("#)
    private static let takenPart = Pattern(#"^\s*(?:\w+ \?\? )?(?:try )?"# + source)

    /// A write that hands its account on is asked inside the door, and one
    /// that takes back only the very entry it saw (`ifStill`) finds no other.
    /// `epoch` is not among them: it tells the accounts of the Mär service
    /// apart, not the users of a server.
    static let named = Pattern(#"\b(?:turn|account|round|stamp|ifStill): (?!nil\b)(\w*)"#)
    /// The same, read only in the call itself.
    static let live = Pattern(#"\b(?:turn|account|round|stamp): "# + source)

    /// What puts something down on the device or sends it to a server.
    static let write = Pattern(#"(?:\bdefaults|\bstore|\bAppStorageKeys)\.(?:set|removeObject)\(|\bAppStorageKeys\.remove\(|\bAppStorageKeys\.\w+Value = |\b[aA]blage\.save\w*\(|\bKeychainStore\.save\(|\bListeningStore\.(?:record\w*|note\w*|store|adopt\w*|markMoved|merge|clear\w*|takeAway|giveBack)\(|\.enqueue\(|\.remove\((?=itemId:)|\.(?:setEntry|removeEntries)\(|\.(?:updateProgress|writeEpisodeProgress|createBookmark|deleteBookmark|createPlaylist|addSongs|createPodcast|subscribeOnServer|upload\w+|noteLocalProgress|noteListeningHistory|noteEpisodeHeard)\("#)

    /// The other calls that change something at a server.
    static let verb = Pattern(#"\.(?:setFavorite|star|scrobble|countPlay|markPlayed|setPlaybackPosition|renamePlaylist|deletePlaylist|removeSongs|removePlaylistSongs|removeFromPlaylist|updatePlaylist|addToPlaylist|updateEpisodeProgress|updateItemCover|deleteLibraryItem|downloadEpisodes|registerDevice)\("#)

    // MARK: The properties that keep

    private static let property = Pattern(#"\bvar (\w+)(?:: [^={\n]+)? \{"#)
    private static let setter = Pattern(#"\b(?:didSet|nonmutating set|set)(?: ?\(\w+\))? \{"#)
    private static let keeps = Pattern(#"(?:\bdefaults|\bstore|\bAppStorageKeys)\.(?:set|removeObject)\(|\bAppStorageKeys\.remove\("#)

    /// The properties of a file whose setter puts the value down: to assign
    /// one is a write. Those named `…Value` are among the words above.
    static let keepers = FileMemo<[String]> { file in
        guard keeps.isFound(in: file.code) else { return [] }
        let code = file.uncommented
        let bytes = Array(code.utf8)
        return property.places(in: code).compactMap { place in
            guard !place.groups[1].hasSuffix("Value"), let end = SwiftBrackets.closing(bytes, from: place.end - 1) else { return nil }
            let body = Array(bytes[(place.end - 1)...end])
            guard let head = setter.places(in: String(decoding: body, as: UTF8.self)).first,
                  let last = SwiftBrackets.closing(body, from: head.end - 1),
                  keeps.isFound(in: String(decoding: body[head.end...last], as: UTF8.self)) else { return nil }
            return place.groups[1]
        }
    }

    /// An assignment to such a property or a change in it. Without a holder
    /// before the dot it is one only in the file that has the property.
    static func assignment(to names: Set<String>) -> Pattern {
        Pattern(#"(?<!let )(?<!var )(?:(\b\w+|[)\]?!])\.)?\b("# + names.sorted().joined(separator: "|")
            + #")(?:\[[^\]\n]*\])?(?: = |\.(?:insert|remove\w*|append|formUnion|subtract|merge|update\w*)\()"#)
    }

    // MARK: The functions

    private static let head = Pattern(#"\b(?:func (\w+)|init\??)(?:<[^>\n]*>)?\("#)

    /// The functions of a file with their bodies, comments out. A default
    /// in a head may hold braces, so the body opens behind the arguments.
    static func functions(of file: TreeFile) -> [(name: String, body: String)] {
        let code = Array(file.uncommented.utf8)
        var found: [(String, String)] = []
        for place in head.places(in: file.uncommented) {
            guard let arguments = SwiftBrackets.closing(code, from: place.end - 1) else { continue }
            var open = arguments + 1
            // A requirement of a protocol has no body: the next line begins another.
            while open < code.count, code[open] != UInt8(ascii: "{"), code[open] != UInt8(ascii: "}"),
                  !(code[open] == 10 && open + 1 < code.count && code[open + 1] == 10) { open += 1 }
            guard open < code.count, code[open] == UInt8(ascii: "{"), let end = SwiftBrackets.closing(code, from: open) else { continue }
            found.append((place.text.contains("func") ? place.groups[1] : "init", String(decoding: code[open...end], as: UTF8.self)))
        }
        return found
    }

    /// The calls of the functions of a file that write and neither wait nor
    /// ask; nil when it has none.
    static func helpers(among functions: [(name: String, body: String)], writes: (String) -> [Pattern.Place]) -> Pattern? {
        let names = Set(functions.filter { name, body in
            name != "init" && !wait.isFound(in: body) && !question.isFound(in: body) && !writes(body).isEmpty
        }.map(\.name))
        guard !names.isEmpty else { return nil }
        return Pattern(#"(?<!func )(?<![\w.])(?:(?:self|Self)\??\.)?(?:"# + names.sorted().joined(separator: "|") + #")\("#)
    }

    // MARK: Reading a body

    /// In the order they are taken where two stand at one place.
    private enum Step: Int {
        case open, label, close, wait, question, stamp, write
    }

    private static let condition = Pattern(#"(?<!#)\bif "#)
    private static let choice = Pattern(#"(?m)\bswitch [^\n]*\{$"#)
    private static let label = Pattern(#"(?m)^ *(?:case\b|default:|@unknown default:)"#)
    private static let leaving = Pattern(#"^(?:(?:case\b[^\n]*|default): *)?(?:return|throw|continue)\b"#)
    private static let otherwise = Pattern(#"^\s*else\b"#)

    /// One body, with its text as bytes.
    private struct Body {
        let text: String
        let bytes: [UInt8]

        init(_ text: String) {
            self.text = text
            bytes = Array(text.utf8)
        }

        func string(_ range: Range<Int>) -> String { String(decoding: bytes[range], as: UTF8.self) }
        func lineStart(_ at: Int) -> Int { (bytes[..<at].lastIndex(of: 10) ?? -1) + 1 }
        func lineEnd(_ at: Int) -> Int { bytes[at...].firstIndex(of: 10) ?? bytes.count }

        /// Whether the last line before `at`, read from `start` on at the
        /// earliest, leaves the function or the turn of the loop.
        func leaves(before at: Int, from start: Int = 0) -> Bool {
            var end = at
            while end > 0, bytes[end - 1] == 10 || bytes[end - 1] == 32 { end -= 1 }
            return leaving.isFound(in: string(min(end, max(start, lineStart(end)))..<end).trimmingCharacters(in: .whitespaces))
        }

        /// Where the `if` ends whose condition asks at `at`, with its `else`;
        /// nil when the question counts for all that follows.
        func endOfCondition(at: Int, conditions: [Pattern.Place]) -> Int? {
            guard let start = conditions.last(where: { $0.end <= at })?.end,
                  !bytes[start..<at].contains(UInt8(ascii: "{")), !bytes[start..<at].contains(UInt8(ascii: "}")),
                  let open = bytes[at...].firstIndex(of: UInt8(ascii: "{")), var end = SwiftBrackets.closing(bytes, from: open),
                  !leaves(before: end, from: open + 1) else { return nil }
            while otherwise.isFound(in: string(end + 1..<min(bytes.count, end + 40))),
                  let next = bytes[(end + 1)...].firstIndex(of: UInt8(ascii: "{")),
                  let last = SwiftBrackets.closing(bytes, from: next) { end = last }
            return end
        }

        /// The parts of the tuple that opens at `open`, between its own commas.
        func parts(from open: Int) -> [Range<Int>] {
            guard let end = SwiftBrackets.closing(bytes, from: open) else { return [] }
            var (found, start, at, inString) = ([Range<Int>](), open + 1, open + 1, false)
            while at < end {
                if inString, bytes[at] == UInt8(ascii: "\\") { at += 2; continue }
                if bytes[at] == UInt8(ascii: "\"") { inString.toggle() }
                if !inString {
                    if [UInt8(ascii: "("), UInt8(ascii: "["), UInt8(ascii: "{")].contains(bytes[at]) {
                        at = SwiftBrackets.closing(bytes, from: at) ?? at
                    } else if bytes[at] == UInt8(ascii: ",") {
                        found.append(start..<at)
                        start = at + 1
                    }
                }
                at += 1
            }
            return found + [start..<end]
        }

        /// The labels of the switch that opens at `open`, none of one in it.
        func labels(from open: Int, to end: Int, among all: [Pattern.Place]) -> [Int] {
            var (inner, at, inString) = ([ClosedRange<Int>](), open + 1, false)
            while at < end {
                if inString, bytes[at] == UInt8(ascii: "\\") { at += 2; continue }
                if bytes[at] == UInt8(ascii: "\"") { inString.toggle() }
                if !inString, bytes[at] == UInt8(ascii: "{"), let close = SwiftBrackets.closing(bytes, from: at) {
                    inner.append(at...close)
                    at = close
                }
                at += 1
            }
            return all.map(\.start).filter { place in place > open && place < end && !inner.contains { $0.contains(place) } }
        }
    }

    /// The stamps a body takes, each name with the place that gives it.
    private static func stamps(in body: Body) -> [(name: String, start: Int, end: Int)] {
        let alone = taken.places(in: body.text).map { (name: $0.groups[1], start: $0.start, end: $0.end) }
        return alone + several.places(in: body.text).flatMap { place -> [(name: String, start: Int, end: Int)] in
            let names = place.groups[1].components(separatedBy: ", ")
            return zip(names, body.parts(from: place.end - 1)).compactMap { name, part in
                takenPart.isFound(in: body.string(part)) ? (name: name, start: part.lowerBound, end: part.upperBound) : nil
            }
        }
    }

    /// What a body still knows at one place of its text.
    private struct State {
        var waited = false
        /// The stamps taken behind a wait.
        var late: Set<String> = []
        /// Where the questions of an `if` end.
        var ends: [Int] = []
        /// By switch: whether a wait came before it, whether one of its
        /// cases that goes on ended behind one, and whether one was read.
        var switches: [Int: (before: Bool, after: Bool, begun: Bool)] = [:]
    }

    /// How many of `writes` stand behind a wait with no question between.
    static func unasked(_ text: String, writes: [Pattern.Place]) -> Int {
        let waits = wait.places(in: text)
        guard !writes.isEmpty, !waits.isEmpty else { return 0 }
        let body = Body(text)
        let stamps = Self.stamps(in: body), conditions = condition.places(in: text), labels = label.places(in: text)
        var steps: [(at: Int, step: Step, of: Int)] = []
        for (index, place) in waits.enumerated() {
            // The wait of the write itself comes behind it.
            let end = body.lineEnd(place.start)
            let own = place.text == "await" ? writes.last(where: { $0.start > place.start && $0.start < end }) : nil
            steps.append((at: own?.end ?? place.start, step: .wait, of: index))
        }
        // To take a stamp asks nothing.
        steps += question.places(in: text).filter { asked in
            !stamps.contains { $0.start <= asked.start && asked.start < $0.end }
        }.map { (at: $0.start, step: .question, of: 0) }
        steps += stamps.enumerated().map { (at: $1.start, step: .stamp, of: $0) }
        steps += writes.enumerated().map { (at: $1.start, step: .write, of: $0) }
        for place in choice.places(in: text) {
            guard let end = SwiftBrackets.closing(body.bytes, from: place.end - 1) else { continue }
            steps += [(at: place.end - 1, step: .open, of: place.end), (at: end, step: .close, of: place.end)]
            steps += body.labels(from: place.end - 1, to: end, among: labels).map { (at: $0, step: .label, of: place.end) }
        }

        var state = State()
        var count = 0
        for (at, step, of) in steps.sorted(by: { ($0.at, $0.step.rawValue) < ($1.at, $1.step.rawValue) }) {
            if state.ends.contains(where: { $0 < at }) {
                state.waited = true
                state.ends.removeAll { $0 < at }
            }
            switch step {
            case .open: state.switches[of] = (state.waited, false, false)
            case .label:
                guard let known = state.switches[of] else { continue }
                state.switches[of] = (known.before, known.after || (known.begun && state.waited && !body.leaves(before: at)), true)
                state.waited = known.before
            case .close: state.waited = (state.waited && !body.leaves(before: at)) || state.switches[of]?.after == true
            case .wait: state.waited = true
            case .question:
                let line = body.string(body.lineStart(at)..<body.lineEnd(at))
                guard !state.late.contains(where: { Pattern(#"\b"# + $0 + #"\b"#).isFound(in: line) }) else { continue }
                if state.waited, let end = body.endOfCondition(at: at, conditions: conditions) { state.ends.append(end) }
                state.waited = false
            case .stamp:
                if state.waited { state.late.insert(stamps[of].name) } else { state.late.remove(stamps[of].name) }
            case .write:
                if state.waited, !carriesItsAccount(writes[of], in: body, late: state.late) { count += 1 }
            }
        }
        return count
    }

    private static func carriesItsAccount(_ write: Pattern.Place, in body: Body, late: Set<String>) -> Bool {
        guard body.bytes[write.end - 1] == UInt8(ascii: "("), let end = SwiftBrackets.closing(body.bytes, from: write.end - 1) else { return false }
        let call = body.string(write.start..<end + 1)
        return !live.isFound(in: call) && named.matches(in: call).contains { !late.contains($0[1]) }
    }
}
