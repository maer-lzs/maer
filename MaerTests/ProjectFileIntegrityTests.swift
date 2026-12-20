// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation

/// Fence against Xcode's automatic pbxproj damage: with the project open,
/// Xcode injects a reference to the project INTO ITSELF whenever the tree
/// underneath changes (measured three times in one day). The build survives,
/// so nothing notices until it is committed. This turns the guard into the
/// evidence chain: the run goes red BEFORE the commit, not silently healed
/// afterwards.
///
/// The project file is read from the source path baked in at compile time. If
/// it is not readable (a run on a device, a copied checkout), the case reports
/// nothing rather than failing on the environment. The check has value where
/// the damage happens, on the build machine.
struct ProjectFileIntegrityTests {
    private static var projectFile: String? {
        let testsDir = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        let url = testsDir.deletingLastPathComponent()
            .appendingPathComponent("Maer.xcodeproj/project.pbxproj")
        return try? SourceTree.text(url)
    }

    /// Zero, not one: the last remaining `wrapper.pb-project` entry was the
    /// ORIGINAL injection. A full self-subproject reference (file
    /// reference + Products group + `projectReferences` entry), not the
    /// orphan line it looked like. It is gone since the root fix, so the
    /// fence now says what it means instead of tolerating one corpse.
    /// A player or sync call in a view's body EXPRESSION runs as often as
    /// the body is evaluated. Measured: a stop and three whole-pot writes
    /// named "body" as their caller. Calls belong in handlers (.task,
    /// .onChange, .onAppear, .onDisappear, Button, .refreshable, Task).
    /// The scan walks back from each call to the nearest enclosing marker:
    /// a handler passes, `var body` is the offender.
    static func bodyLevelPlayerOrSyncCalls(in text: String) -> [Int] {
        let lines = text.components(separatedBy: "\n")
        let calls = [".stop(", ".pause(", ".play(", "reconcile("]
        // A local binding is not a handler, and a computed view property is
        // a body expression with the same behaviour as `body` itself.
        let handlers = [".task", ".onChange", ".onAppear", ".onDisappear", ".onReceive",
                        ".refreshable", "Button", "Task {", "Task.detached", "func ",
                        ".onTapGesture", ".onSubmit", ".confirmationDialog", ".alert(",
                        ".sheet(", ".swipeActions", ".contextMenu", "Menu", ".toolbar",
                        "init("]
        var offenders: [Int] = []
        for (index, raw) in lines.enumerated() {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.hasPrefix("//"), calls.contains(where: { line.contains($0) }) else { continue }
            var cursor = index - 1
            while cursor >= 0 {
                let above = lines[cursor].trimmingCharacters(in: .whitespaces)
                if above.hasPrefix("var body") || Self.isComputedViewProperty(above) {
                    offenders.append(index + 1); break
                }
                if handlers.contains(where: { above.contains($0) }) { break }
                cursor -= 1
            }
        }
        return offenders
    }

    /// `var content: some View {`, with or without access modifiers and
    /// a `@ViewBuilder`. Stored properties and non-view computeds pass.
    static func isComputedViewProperty(_ line: String) -> Bool {
        guard line.contains("var "), line.contains("some View"), line.hasSuffix("{") else { return false }
        return !line.contains("=")
    }

    @Test("no player or sync call in a view body expression", .needsTheSources)
    func viewBodiesDoNotDrivePlayerOrSync() throws {
        var offenders: [String] = []
        for file in Self.sourceFiles() where file.path.contains("/Sources/Views/") {
            let text = try SourceTree.text(file)
            for line in Self.bodyLevelPlayerOrSyncCalls(in: text) {
                offenders.append("\(file.lastPathComponent):\(line)")
            }
        }
        #expect(offenders.isEmpty, "these views drive the player or the sync from body: \(offenders)")
        // Red probe in both directions: a call right under `var body` is
        // caught, the same call inside a handler is not.
        let bad = "struct V: View {\n    var body: some View {\n        Text(\"x\")\n        coordinator.viewModel?.stop()\n    }\n}"
        #expect(Self.bodyLevelPlayerOrSyncCalls(in: bad) == [4])
        let good = "struct V: View {\n    var body: some View {\n        Text(\"x\").onDisappear {\n            coordinator.viewModel?.stop()\n        }\n    }\n}"
        #expect(Self.bodyLevelPlayerOrSyncCalls(in: good).isEmpty)
        // A local binding between body and the call is no handler.
        let letBefore = "struct V: View {\n    var body: some View {\n        let x = 1\n        coordinator.viewModel?.stop()\n    }\n}"
        #expect(Self.bodyLevelPlayerOrSyncCalls(in: letBefore) == [4])
        // A computed view property is a body expression too.
        let computed = "struct V: View {\n    @ViewBuilder private var content: some View {\n        PodcastCloudSync.shared.reconcile()\n    }\n}"
        #expect(Self.bodyLevelPlayerOrSyncCalls(in: computed) == [3])
    }

    @Test("pbxproj: the project never references itself", .needsTheProjectFile)
    func noSelfReference() throws {
        // The condition on the case has already decided that the file is
        // there. If it is missing here anyway, it is unreadable, and that is a
        // finding and no abstention.
        let text = try #require(Self.projectFile, "die Projektdatei liegt da und ist nicht lesbar")
        let count = text.components(separatedBy: "wrapper.pb-project").count - 1
        #expect(count == 0,
                "the project references itself — Xcode injected it; heal with git checkout -- Maer.xcodeproj/project.pbxproj")
    }

    /// The app target's synchronised group carries
    /// `path = Sources`. That is the STRUCTURAL guarantee behind two things
    /// that used to need maintenance: the project file cannot reference
    /// itself (it lies outside the swept folder), and nothing from the repo
    /// root. Docs, screenshots, test fixtures, tooling config, the local
    /// key file. Can be swept into the app bundle. Lose the path and both
    /// problems return silently, so it is nailed down here.
    /// The app-store permission (LICENSE-ADDITIONAL-TERMS, part 1) can only be granted
    /// because he is the SOLE rights holder. And he is that only as long as the
    /// project pulls in no third-party dependency. A silently added
    /// SPM dependency would bring foreign code (and a foreign licence) into the same
    /// binary and would hollow out the exception without anyone
    /// noticing. That is why the number is nailed down here: 0.
    /// GPL § 7 requires the notice of additional terms expressly **in
    /// the source files**. Not only in the root. A
    /// new file without this line would let the condition silently lapse, and
    /// nobody would notice. The same mechanism as with the pbxproj fence.
    @Test("every source file carries copyright, SPDX and the additional-terms notice", .needsTheSources)
    func everySourceFileCarriesTheLicenceHeader() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
        var offenders: [String] = []
        var checked = 0
        for folder in ["Sources", "MaerWidgets", "LiveActivityWidget"] {
            let dir = root.appendingPathComponent(folder)
            for url in SourceTree.files(under: dir) where url.pathExtension == "swift" {
                guard let text = try? SourceTree.text(url) else { continue }
                checked += 1
                let head = text.prefix(400)
                if !head.contains("Copyright (C)")
                    || !head.contains("SPDX-License-Identifier: GPL-3.0-or-later")
                    || !head.contains("see LICENSE-ADDITIONAL-TERMS") {
                    offenders.append(url.lastPathComponent)
                }
            }
        }
        #expect(checked > 0, "der Zaun hat keine Quelldatei gelesen, also misst er nichts")
        #expect(offenders.isEmpty,
                "source files without the full licence header — GPL §7 requires the notice in the files")
    }

    @Test("no third-party dependency sneaks in (the licence exception rests on it)", .needsTheProjectFile)
    func noExternalDependencies() throws {
        // The condition on the case has already decided that the file is
        // there. If it is missing here anyway, it is unreadable, and that is a
        // finding and no abstention.
        let text = try #require(Self.projectFile, "die Projektdatei liegt da und ist nicht lesbar")
        #expect(!text.contains("XCRemoteSwiftPackageReference"),
                "a new SPM dependency changes the licence situation — see LICENSE-ADDITIONAL-TERMS")
        #expect(!text.contains("XCLocalSwiftPackageReference"))
        #expect(!text.contains("packageProductDependencies = (\n\t\t\t\tXC"),
                "a package product was linked into a target")
        // Both licence documents ship with the app (same reason LICENSE does).
        #expect(text.contains("LICENSE-ADDITIONAL-TERMS in Resources"),
                "the additional terms must travel with the binary they apply to")
    }

    /// A complete JWT stood in plain text in an ordinary
    /// view file. So in the public mirror and permanently in the
    /// history. The access has been rolled back; this fence makes sure that
    /// nothing like it comes back for testing. JWTs have a recognizable form
    /// (`eyJ` = base64 of `{"`), which suffices as a pattern.
    @Test("no access token is hard-coded in the sources", .needsTheSources)
    func noHardCodedTokens() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
        var offenders: [String] = []
        var checked = 0
        for folder in ["Sources", "MaerWidgets", "LiveActivityWidget"] {
            let dir = root.appendingPathComponent(folder)
            for url in SourceTree.files(under: dir) where url.pathExtension == "swift" {
                guard let text = try? SourceTree.text(url) else { continue }
                checked += 1
                // A JWT in the source text: "eyJ" followed by base64 and a dot.
                if text.range(of: #""eyJ[A-Za-z0-9_-]{8,}\."#, options: .regularExpression) != nil {
                    offenders.append(url.lastPathComponent)
                }
            }
        }
        #expect(checked > 0, "der Zaun hat keine Quelldatei gelesen, also misst er nichts")
        #expect(offenders.isEmpty,
                "a JWT is hard-coded in the sources — credentials belong in App Store Connect's review notes, never in a shipped file")
    }

    /// SIX hand-maintained user-agent strings with four
    /// version values and two addresses. One of them named the private forge and
    /// went outside with every artist-image fetch. Now there is exactly
    /// one, derived from the bundle version. The fence holds that: no
    /// hard-coded `Maer/<digit>` any more in the sources, and the one
    /// definition lives in `AppUserAgent`.
    @Test("exactly one User-Agent, and no hard-coded version literal", .needsTheSources)
    func oneUserAgent() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
        let dir = root.appendingPathComponent("Sources")
        var literals: [String] = []
        var definitions = 0
        var checked = 0
        for url in SourceTree.files(under: dir) where url.pathExtension == "swift" {
            guard let text = try? SourceTree.text(url) else { continue }
            checked += 1
            if url.lastPathComponent == "AppUserAgent.swift" {
                definitions += text.components(separatedBy: "\"Maer/\\(").count - 1
                continue
            }
            if text.range(of: #""Maer/[0-9]"#, options: .regularExpression) != nil {
                literals.append(url.lastPathComponent)
            }
        }
        #expect(checked > 0, "der Zaun hat keine Quelldatei gelesen, also misst er nichts")
        #expect(literals.isEmpty,
                "a hard-coded User-Agent version — it drifts, and one of them once carried the private forge")
        #expect(definitions == 1, "the identification is defined exactly once")
    }

    /// An identifier on the CONTAINER folds the subtree into one
    /// element. The playlist card carried its name from outside, and so
    /// card, details pill and shuffle corner reported the same one: three
    /// controls, one name, the same thing three times for VoiceOver. The fence
    /// holds the form, not the one place found; an identifier belongs on
    /// the element it means. The red probe is in the test itself.
    @Test("no accessibility identifier sits on a card container", .needsTheSources)
    func identifiersNameTheElementNotTheContainer() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
        let dir = root.appendingPathComponent("Sources/Views")
        var offenders: [String] = []
        var checked = 0
        for url in SourceTree.files(under: dir) where url.pathExtension == "swift" {
            guard let text = try? SourceTree.text(url) else { continue }
            checked += 1
            let lines = text.components(separatedBy: "\n")
            for (index, line) in lines.enumerated()
            where line.contains(".accessibilityIdentifier(") {
                guard let previous = Self.constructedComponent(before: index, in: lines) else { continue }
                offenders.append("\(url.lastPathComponent):\(index + 1) \(previous)")
            }
        }
        #expect(checked > 0, "der Zaun hat keine Quelldatei gelesen, also misst er nichts")
        #expect(offenders.isEmpty,
                "the name lands on the container and swallows the names of the controls inside")
        // Red probe: the old form is recognized.
        let old = ["ForEach(sources) { source in",
                   "    PlaylistCard(source: source, playerCoordinator: playerCoordinator)",
                   "        .accessibilityIdentifier(\"server-playlist-\\(source.id)\")"]
        #expect(Self.constructedComponent(before: 2, in: old) == "PlaylistCard")
        // …and the right form is not: the card names itself.
        let now = ["Button { open() } label: { … }",
                   "    .buttonStyle(.plain)",
                   "    .accessibilityIdentifier(Self.identifier(for: source))"]
        #expect(Self.constructedComponent(before: 2, in: now) == nil)
    }

    /// The component call above an identifier line, if there is one.
    /// Only the next carrying line counts: if a modifier stands in
    /// between, the identifier hangs on it and not on the component.
    private static func constructedComponent(before index: Int, in lines: [String]) -> String? {
        var cursor = index - 1
        while cursor >= 0 {
            let line = lines[cursor].trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("//") { cursor -= 1; continue }
            guard !line.hasPrefix(".") else { return nil }
            let pattern = #"\b([A-Z][A-Za-z0-9]*(?:Card|Cell|Tile|Grid|Stage))\s*\("#
            guard let range = line.range(of: pattern, options: .regularExpression) else { return nil }
            return String(line[range].dropLast().trimmingCharacters(in: .whitespaces))
        }
        return nil
    }

    /// The eight catalog sources had a second, hand-written
    /// activation system. The default stood 35× in eleven files. All 35
    /// agreed; nobody enforced that,
    /// a `bool(forKey:)` in one place would have tipped it.
    /// Now it stands once per source in `AppStorageKeys`. Without this fence
    /// the cleanup day is undone in three months.
    @Test("the default 'on' lives in exactly one file", .needsTheSources)
    func noScatteredDefaults() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
        let dir = root.appendingPathComponent("Sources")
        var offenders: [String] = []
        var checked = 0
        for url in SourceTree.files(under: dir) where url.pathExtension == "swift" {
            if url.lastPathComponent == "AppStorageKeys.swift" { continue }
            guard let text = try? SourceTree.text(url) else { continue }
            checked += 1
            if text.contains("as? Bool ?? true") { offenders.append(url.lastPathComponent) }
        }
        #expect(checked > 0, "der Zaun hat keine Quelldatei gelesen, also misst er nichts")
        #expect(offenders.isEmpty,
                "a default value composed outside AppStorageKeys — that is how 35 copies grew")
    }

    @Test("pbxproj: the app target syncs Sources, not the repo root", .needsTheProjectFile)
    func appTargetSyncsSourcesOnly() throws {
        // The condition on the case has already decided that the file is
        // there. If it is missing here anyway, it is unreadable, and that is a
        // finding and no abstention.
        let text = try #require(Self.projectFile, "die Projektdatei liegt da und ist nicht lesbar")
        #expect(text.contains("path = Sources;"),
                "the synchronised app group lost `path = Sources` — the repo root would be swept again (self-reference + bundle pollution)")
        #expect(text.contains("Config/App.xcconfig"),
                "the app target lost its base configuration")
        // What the app genuinely needs from the root is explicit now.
        #expect(text.contains("Assets.xcassets in Resources"),
                "the asset catalogue lives in the repo root and must stay explicitly referenced")
        #expect(text.contains("LICENSE in Resources"),
                "the licence is shipped on purpose (GPL) and must stay explicitly referenced")
    }

    /// The listening mark is `[position, timestamp, duration at the time]`.
    /// An entry with a third value is VALID. Anything checking `count == 2`
    /// discards it silently; that happened three times (the iCloud sync would
    /// have stopped played episodes from travelling, the player would have lost
    /// resume, and the measuring instrument filtered out exactly the entries it
    /// was built to measure).
    ///
    /// The fence knows the KEY, not the number: `count == 2` is perfectly
    /// correct elsewhere (byte frames in the download manager, URL parts, lyric
    /// timestamps) and must not be caught with it.
    @Test("no reader of localPosition checks for count == 2", .needsTheSources)
    func noPositionReaderChecksForExactlyTwo() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
        let sources = root.appendingPathComponent("Sources")
        let files = SourceTree.files(under: sources).filter { $0.pathExtension == "swift" }
        var offenders: [String] = []
        for file in files {
            guard let text = try? SourceTree.text(file) else { continue }
            let lines = text.components(separatedBy: "\n")
            for (index, line) in lines.enumerated() where line.contains("localPosition") {
                // Read and shape check often sit on consecutive lines (a
                // multi-line guard), so a small window catches both.
                let window = lines[index..<min(index + 4, lines.count)].joined(separator: " ")
                if window.contains("count == 2") {
                    offenders.append("\(file.lastPathComponent):\(index + 1)")
                }
            }
        }
        #expect(offenders.isEmpty,
                "these readers silently discard entries that carry a stored duration: \(offenders)")
    }

    /// The reader fence alone was not enough: a writer that stores a raw
    /// `[position, ts]` drops the reference point just as silently. The
    /// five-second writer in the player did it on every playback. So
    /// `localPosition` is only written through `ProgressMark`
    /// (`entry`/`advancing`/`supplementing`) or by moving an existing value
    /// unchanged. Never an array literal.
    ///
    /// The detector reads STATEMENTS, not lines: the Apple import wrote its
    /// literal with the bracket on the next line, and the line-window version
    /// of this fence ran green at exactly its target class. The proof run
    /// below feeds that real offender back in.
    private static func rawPositionWriters(in text: String) -> [Int] {
        var offenders: [Int] = []
        var search = text.startIndex
        while let hit = text.range(of: ".set(", range: search..<text.endIndex) {
            search = hit.upperBound
            // The statement ends at the parenthesis that CLOSES the call. A
            // fixed-size window read past it into the next function and
            // condemned an innocent writer for its neighbour's key.
            guard let end = Self.matchingParen(in: text, openAfter: hit.upperBound) else { continue }
            let statement = text[hit.lowerBound..<end]
                .components(separatedBy: .whitespacesAndNewlines).joined()
            guard statement.hasPrefix(".set([") else { continue }
            guard statement.contains("localPosition") else { continue }
            offenders.append(text[..<hit.lowerBound].filter { $0 == "\n" }.count + 1)
        }
        return offenders
    }

    /// Index just past the `)` that closes an already-open parenthesis.
    private static func matchingParen(in text: String,
                                      openAfter index: String.Index) -> String.Index? {
        var depth = 1
        var i = index
        while i < text.endIndex {
            if text[i] == "(" { depth += 1 }
            if text[i] == ")" {
                depth -= 1
                if depth == 0 { return text.index(after: i) }
            }
            i = text.index(after: i)
        }
        return nil
    }

    @Test("no array literal is written to a localPosition key", .needsTheSources)
    func noRawArrayIsWrittenToAPositionKey() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
        let sources = root.appendingPathComponent("Sources")
        let files = SourceTree.files(under: sources).filter { $0.pathExtension == "swift" }
        var offenders: [String] = []
        for file in files {
            guard let text = try? SourceTree.text(file) else { continue }
            for line in Self.rawPositionWriters(in: text) {
                offenders.append("\(file.lastPathComponent):\(line)")
            }
        }
        #expect(offenders.isEmpty,
                "these writers build the entry themselves and lose the stored duration: \(offenders)")
    }

    /// Second proof run, from the day the fence condemned an innocent writer:
    /// a fixed window read past the closing parenthesis into the NEXT
    /// function and borrowed its key. The two statements below are the real
    /// pair. The flushed witness (legitimate, two values, its own key) and
    /// the backup removal that follows it.
    @Test("the writer fence ends at the parenthesis, not at the character window")
    func writerFenceStopsAtTheStatementEnd() {
        #expect(Self.rawPositionWriters(in: """
                defaults.set([position, atMs], forKey: AppStorageKeys.flushedPosition(itemId))
            }

            static func clearBackup(_ itemId: String) {
                defaults.removeObject(forKey: AppStorageKeys.localPosition(itemId))
            }
        """).isEmpty, "ein Schreiber wird fuer den Schluessel seines Nachbarn verurteilt")
    }

    /// The proof run: the fence must FIND the shape it went blind on. The
    /// import's literal, verbatim, with the bracket on its own line.
    @Test("the position fence catches the multi-line literal it once missed")
    func positionFenceCatchesTheOldImportShape() {
        let oldImport = """
                UserDefaults.standard.set(
                    [time, Date().timeIntervalSince1970 * 1000],
                    forKey: AppStorageKeys.localPosition(episode.guid)
                )
        """
        #expect(Self.rawPositionWriters(in: oldImport).count == 1)
        // The single-line spelling stays caught, and the sanctioned writers
        // stay exempt. The fence names literals, not ProgressMark calls.
        #expect(Self.rawPositionWriters(
            in: "defaults.set([pos, ts], forKey: AppStorageKeys.localPosition(id))").count == 1)
        #expect(Self.rawPositionWriters(
            in: "defaults.set(ProgressMark.advancing(a, position: p, duration: d, nowMs: t), forKey: AppStorageKeys.localPosition(id))").isEmpty)
    }

    /// **Whoever answers "played" calls `ProgressMark`.**
    ///
    /// The pattern behind five occurrences was not sloppiness: the rule lived
    /// at the places where it had been reported, and nowhere did it say that it
    /// applies everywhere. Two forms are expressible and both fail silently, so
    /// the test fails instead of the user:
    ///  * a comparison against a duration outside `ProgressMark`
    ///  * `.last` used as a timestamp on a `localPosition` entry (since the
    ///    third value exists, `.last` is the DURATION)
    ///
    /// An exemption is bound to the LINE, not to a file: a marker
    /// `// progress-fence: server payload` next to the comparison. A file name
    /// in a list at the other end of the project exempts everything in it
    /// forever. A 700-line provider went blind that way, and the tenth
    /// occurrence of this very class hid behind it.
    /// One line's verdict, factored so the proof run below can feed the fence
    /// the exact shapes it went blind on.
    private static func playedReimplementations(inLine line: String) -> [String] {
        let code = line.split(separator: "/").first.map(String.init) ?? line
        guard !line.contains("progress-fence:") else { return [] }
        var kinds: [String] = []
        // The FORM, not three names: a position held against "a length minus
        // a number" is the played threshold, whatever the length is called
        // (`dur - 1` and `marked - 1` slipped past a list of names).
        if code.range(of: #">=\s*[A-Za-z_][A-Za-z0-9_.]*\s*-\s*[0-9]"#, options: .regularExpression) != nil {
            kinds.append("Dauer-Vergleich")
        }
        // The book's numeric "complete" has one home, `BookProgress.completeFraction`.
        if code.contains("0.9999") { kinds.append("Fertig-Anteil") }
        return kinds
    }

    /// `.last` on a progress entry, read as STATEMENTS like the writer fence.
    /// The eighth occurrence broke the expression between `)?` and `.last`
    /// across two lines, and the line-based read fence (and the line-based
    /// sweep that claimed the repo clean) were blind exactly like the writer
    /// fence had been before its proof run.
    ///
    /// Two spellings of the read are known: the key builder in the expression
    /// (`localPosition(`) and the snapshot form (`positions[`). The seventh
    /// occurrence hid behind the second, the eighth behind the line break.
    private static func lastAsTimestampReads(in text: String) -> [Int] {
        var offenders: [Int] = []
        for needle in ["localPosition(", "positions["] {
            var search = text.startIndex
            while let hit = text.range(of: needle, range: search..<text.endIndex) {
                search = hit.upperBound
                let windowEnd = text.index(hit.upperBound, offsetBy: 160, limitedBy: text.endIndex) ?? text.endIndex
                let window = text[hit.lowerBound..<windowEnd]
                guard !window.contains("progress-fence:") else { continue }
                let collapsed = window.components(separatedBy: .whitespacesAndNewlines).joined()
                // `.last` as its own member. Not `.lastPathComponent` etc.
                if collapsed.range(of: #"\.last($|[^A-Za-z])"#, options: .regularExpression) != nil {
                    offenders.append(text[..<hit.lowerBound].filter { $0 == "\n" }.count + 1)
                }
            }
        }
        return offenders
    }

    @Test("the played decision is not reimplemented anywhere", .needsTheSources)
    func playedDecisionIsNotReimplemented() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
        let sources = root.appendingPathComponent("Sources")
        let files = SourceTree.files(under: sources).filter { $0.pathExtension == "swift" }
        var offenders: [String] = []
        for file in files where file.lastPathComponent != "ProgressMark.swift" {
            guard let text = try? SourceTree.text(file) else { continue }
            for (index, line) in text.components(separatedBy: "\n").enumerated() {
                for kind in Self.playedReimplementations(inLine: line) {
                    offenders.append("\(file.lastPathComponent):\(index + 1) (\(kind))")
                }
            }
            for line in Self.lastAsTimestampReads(in: text) {
                offenders.append("\(file.lastPathComponent):\(line) (.last als Zeitstempel)")
            }
        }
        #expect(offenders.isEmpty,
                "these places reimplement the played decision instead of calling ProgressMark: \(offenders)")
    }

    /// The proof run for the played fence: the spellings it missed before it
    /// read the form (`dur - 1` wrote `isFinished` to Audiobookshelf,
    /// `marked - 1` and `feedDuration - 1` judged the diagnosis) and the
    /// copied "complete" fraction.
    @Test("the played fence finds the form, whatever the length is called")
    func playedFenceFindsTheForm() {
        for line in ["isFinished: dur > 0 && position >= dur - 1",
                     "return entry.position >= marked - 1 ? .played : .unplayed",
                     "if entry.position >= entry.feedDuration - 1 { return .played }",
                     "let done = fraction >= 0.9999"] {
            #expect(!Self.playedReimplementations(inLine: line).isEmpty, "missed: \(line)")
        }
        #expect(Self.playedReimplementations(inLine: "let finished = ProgressMark.reachedEnd(position: p, duration: d)").isEmpty)
        #expect(Self.playedReimplementations(inLine: "static let x = 0.9999   // progress-fence: the one home").isEmpty)
    }

    /// The proof run: the read fence must FIND every shape it went blind on.
    /// The seventh occurrence (snapshot spelling), the optional chain, and the
    /// eighth (the expression broken across two lines).
    @Test("the read fence catches every shape it once missed")
    func readFenceCatchesTheOldShapes() {
        #expect(Self.lastAsTimestampReads(
            in: "            let localTs = snapshot.positions[eqId]?.last ?? 0").count == 1)
        #expect(Self.lastAsTimestampReads(
            in: "let ts = defaults.array(forKey: AppStorageKeys.localPosition(id))?.last").count == 1)
        // The eighth occurrence, verbatim: the line break between `)?` and
        // `.last` blinded the line-based fence AND the line-based sweep.
        let eighth = """
        let ts = (UserDefaults.standard.array(forKey: AppStorageKeys.localPosition(guid)) as? [Double])?
            .last ?? Date().timeIntervalSince1970 * 1000
        """
        #expect(Self.lastAsTimestampReads(in: eighth).count == 1)
        // Sanctioned reads stay exempt. The wrapper and unrelated members.
        #expect(Self.lastAsTimestampReads(
            in: "let ts = ProgressMark.timestamp(snapshot.positions[eqId]) ?? 0").isEmpty)
        #expect(Self.lastAsTimestampReads(
            in: "let name = AppStorageKeys.localPosition(id); let x = url.lastPathComponent").isEmpty)
    }
}
#endif

// MARK: - 🔴 gpodder comparison sets read ONE visibility rule

extension ProjectFileIntegrityTests {
    /// Finds hand-rolled "what does gpodder see" filters: a `.filter {` whose
    /// statement mentions `isTokenFeedURL`. The ONE sanctioned answer is
    /// `GPodderVisibleSubscriptions`. The third instance of "rule sits only
    /// where it was reported" was exactly this: two comparison sets, one of
    /// them missing the mirror half its own comment promised.
    ///
    /// Statements, not lines (same mechanic as the position fence): the
    /// offending filter spanned three lines with the condition on the second.
    static func handRolledGPodderFilters(in text: String) -> [Int] {
        var offenders: [Int] = []
        var search = text.startIndex
        let openers = [".filter", ".first(where:", ".contains(where:", ".compactMap", ".allSatisfy"]
        while let hit = openers.compactMap({ text.range(of: $0, range: search..<text.endIndex) })
                .min(by: { $0.lowerBound < $1.lowerBound }) {
            search = hit.upperBound
            let windowEnd = text.index(hit.upperBound, offsetBy: 240, limitedBy: text.endIndex) ?? text.endIndex
            let statement = text[hit.lowerBound..<windowEnd]
                .components(separatedBy: .whitespacesAndNewlines).joined()
            guard statement.contains("isTokenFeedURL") else { continue }
            offenders.append(text[..<hit.lowerBound].filter { $0 == "\n" }.count + 1)
        }
        return offenders
    }

    @Test("gpodder's visible-subscription rule lives in exactly one place", .needsTheSources)
    func gpodderVisibilityRuleIsNotCopied() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
        let sources = root.appendingPathComponent("Sources")
        let files = SourceTree.files(under: sources).filter { $0.pathExtension == "swift" }
        var offenders: [String] = []
        for file in files {
            // The one sanctioned home carries the rule itself.
            guard file.lastPathComponent != "GPodderVisibleSubscriptions.swift" else { continue }
            guard let text = try? SourceTree.text(file) else { continue }
            for line in Self.handRolledGPodderFilters(in: text) {
                offenders.append("\(file.lastPathComponent):\(line)")
            }
        }
        #expect(offenders.isEmpty,
                "these build their own gpodder comparison set and will drift from the mirror rule: \(offenders)")
    }

    /// Proof run: the fence must find the shape that shipped the 🔴. The
    /// half rule, spread over three lines exactly as it stood.
    @Test("the gpodder fence catches the half-rule filter that shipped")
    func gpodderFenceCatchesTheShippedHalfRule() {
        let shipped = """
                let localByNorm = Dictionary(subs.shows
                    .filter { !PodcastSubscriptions.isTokenFeedURL($0.feedURL) }
                    .map { (PodcastSubscriptions.normalizeFeedURL($0.feedURL), $0.feedURL) },
                    uniquingKeysWith: { a, _ in a })
        """
        #expect(Self.handRolledGPodderFilters(in: shipped).count == 1)
        // The COMPLETE hand-rolled rule is caught too. Copying both halves
        // is still a copy, and the next change would touch only one of them.
        #expect(Self.handRolledGPodderFilters(
            in: ".filter { !PodcastSubscriptions.isTokenFeedURL($0.feedURL) && $0.origin == nil }").count == 1)
        // Reading the one source is not an offence.
        #expect(Self.handRolledGPodderFilters(
            in: "let visible = GPodderVisibleSubscriptions.current()").isEmpty)
    }
}

// MARK: - 🟡 Curated picks come from ONE probed source

extension ProjectFileIntegrityTests {
    /// Finds preview rows that build their items themselves instead of going
    /// through the probed entry point. The class this fences: "the rule was
    /// built where it was reported, the sibling surface stayed unprotected".
    /// `livePicks` covered only the audiobook picks, so "Discover · Music"
    /// kept showing withdrawn archive.org records (fourth instance).
    ///
    /// The boundary is deliberate: FULL pages and grids (CatalogSourcePage)
    /// stay unprobed (dozens of requests per visit) and heal reactively.
    /// Only the row LOADERS are fenced.
    static func unprobedPickRows(in text: String) -> [Int] {
        var offenders: [Int] = []
        var search = text.startIndex
        while let hit = text.range(of: "rows.", range: search..<text.endIndex) {
            search = hit.upperBound
            let windowEnd = text.index(hit.upperBound, offsetBy: 200, limitedBy: text.endIndex) ?? text.endIndex
            let statement = text[hit.lowerBound..<windowEnd]
                .components(separatedBy: .whitespacesAndNewlines).joined()
            // A row assignment that resolves docs itself is the offence.
            guard statement.contains("=docs.compactMap{provider.remember(popular:")
                    || statement.contains("=docs.compactMap{FreeCatalogProvider.shared.remember(popular:")
            else { continue }
            // The wider second cut of an already probed fetch is sanctioned.
            // It is not a preview.
            guard !statement.hasPrefix("rows.tabBooks") else { continue }
            offenders.append(text[..<hit.lowerBound].filter { $0 == "\n" }.count + 1)
        }
        return offenders
    }

    @Test("curated preview rows get their picks through the probed entry point", .needsTheSources)
    func previewPicksComeFromTheProbedEntryPoint() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
        // The preview rows are built in the two loaders; both are read.
        let text = try ["Sources/ViewModels/FreeCatalogLoader.swift", "Sources/ViewModels/CatalogSourceLoader.swift"]
            .map { try String(contentsOf: root.appendingPathComponent($0), encoding: .utf8) }
            .joined(separator: "\n")
        #expect(text.contains("rows.classical = await Self.picks("), "der Zeuge liest die Vorschau-Reihen nicht mehr")
        #expect(Self.unprobedPickRows(in: text).isEmpty,
                "diese Vorschau-Reihe umgeht die Lebend-Probe: \(Self.unprobedPickRows(in: text))")
    }

    /// Proof run: the fence must find the form that shipped.
    @Test("the pick fence catches the unprobed assignment that shipped")
    func pickFenceCatchesTheShippedShape() {
        let shipped = """
                        rows.netlabels = docs.compactMap { provider.remember(popular: $0) }
        """
        #expect(Self.unprobedPickRows(in: shipped).count == 1)
        // The probed entry point is no violation …
        #expect(Self.unprobedPickRows(
            in: "rows.netlabels = await Self.picks(docs, cap: 6, provider: provider)").isEmpty)
        // … and the broader second cut remains expressly allowed.
        #expect(Self.unprobedPickRows(
            in: "rows.tabBooks = docs.compactMap { provider.remember(popular: $0) }").isEmpty)
    }
}

// MARK: - The instrument asks the rule, it does not copy it

extension ProjectFileIntegrityTests {
    @Test("the progress diagnosis does not compare by itself", .needsTheSources)
    func diagnosisAsksTheSharedRule() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
        let text = try String(contentsOf: root.appendingPathComponent(
            "Sources/Models/ProgressDiagnosis.swift"), encoding: .utf8)
        // It MUST call the shared rule …
        #expect(text.contains("SyncRules.shouldRestoreLocalPosition"))
        // … and must not set the comparison beside it (the form that
        // shipped: `localAt > serverAt && abs(...) > 5`).
        let collapsed = text.replacingOccurrences(of: " ", with: "")
        #expect(!collapsed.contains("localAt>serverAt&&abs("),
                "die Startregel ist wieder kopiert statt gefragt")
    }

    /// The start path decides where a book begins. Both witnesses are
    /// judged by the SHARED rules. The same reason as above, and the same
    /// failure mode: identical today, silently divergent the day a tolerance
    /// moves.
    @Test("the start asks both witness rules, instead of comparing by itself", .needsTheSources)
    func startAsksTheSharedWitnessRules() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
        let text = try String(contentsOf: root.appendingPathComponent(
            "Sources/ViewModels/PlayerViewModel.swift"), encoding: .utf8)
        #expect(text.contains("SyncRules.shouldRestoreLocalPosition"))
        #expect(text.contains("SyncRules.shouldPreferFlushedWitness"),
                "der geflusht-Zeuge wird nicht mehr ueber die geteilte Regel entschieden")
        let collapsed = text.replacingOccurrences(of: " ", with: "")
        #expect(!collapsed.contains("flushed[1]>serverUpdateMs&&"),
                "die Zeugen-Regel ist neben die geteilte kopiert")
    }

    /// The witness only helps if it SURVIVES the sync. The deletion is the
    /// shipped shape that caused the null start; it may not come back without
    /// the tombstone beside it.
    @Test("the sync does not delete the witness without replacement", .needsTheSources)
    func syncKeepsAWitness() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
        let text = try String(contentsOf: root.appendingPathComponent(
            "Sources/ViewModels/PlayerViewModel+Sync.swift"), encoding: .utf8)
        let collapsed = text.components(separatedBy: .whitespacesAndNewlines).joined()
        // The statement is unchanged, its expression moved into the stock:
        // the sync notes what it pushed instead of deleting the backup bare.
        #expect(collapsed.contains("ListeningStore.noteFlushed("),
                "der Sync schreibt keinen geflusht-Zeugen mehr")
        #expect(!collapsed.contains("UserDefaults.standard.removeObject(forKey:key)"),
                "der Sync entfernt die Sicherung wieder roh, am Bestand vorbei")
    }

    /// The cached detail is the start source of a
    /// downloaded book. Written only at download time it freezes. The
    /// same class as a stale constant. It must keep a SECOND writer, the
    /// one that carries the
    /// server's answer into it.
    @Test("the cached detail is not written only on download", .needsTheSources)
    func cachedDetailIsKeptCurrent() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
        let manager = try String(contentsOf: root.appendingPathComponent(
            "Sources/Networking/DownloadManager.swift"), encoding: .utf8)
        #expect(manager.contains("func updateCachedProgress(itemId:"),
                "der Fortschreibe-Weg ins gecachte Detail fehlt")
        let sync = try String(contentsOf: root.appendingPathComponent(
            "Sources/ViewModels/PlayerViewModel+Sync.swift"), encoding: .utf8)
        #expect(sync.contains("updateCachedProgress(itemId:"),
                "der Server-Abgleich schreibt seinen Stand nicht mehr ins Detail")
    }
}


// MARK: - One precondition, one scroll helper

extension ProjectFileIntegrityTests {
    /// The journey file as text. The fences here measure its SHAPE, because a
    /// UI test cannot measure itself.
    private static func journeyText() throws -> String {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(
            "MaerUITests/MaerUITests.swift"), encoding: .utf8)
    }

    /// Every hand-rolled loop of the shape
    /// `while !x.exists/.isHittable && n < N { app.swipeUp(); n += 1 }`.
    /// Whitespace-collapsed, so a line break cannot hide one.
    static func handRolledScrollLoops(in text: String) -> Int {
        let collapsed = text.components(separatedBy: .whitespacesAndNewlines).joined()
        let pattern = #"while!\w+(\.firstMatch)?\.(exists|isHittable)&&\w+<\d+\{app\.swipeUp\(\)"#
        let re = try? NSRegularExpression(pattern: pattern)
        return re?.numberOfMatches(in: collapsed,
                                   range: NSRange(collapsed.startIndex..., in: collapsed)) ?? 0
    }

    @Test("the journeys do not roll their own scroll search", .needsTheUITests)
    func journeysUseTheSharedScrollHelper() throws {
        #expect(Self.handRolledScrollLoops(in: try Self.journeyText()) == 0,
                "a journey searches with its own swipe loop again instead of waitScrollingTo")
    }

    /// Proof run: the fence must catch the shape that shipped. Single-line as
    /// well as multi-line, with both predicates.
    @Test("the scroll fence catches the shipped forms")
    func scrollFenceCatchesTheShippedShapes() {
        #expect(Self.handRolledScrollLoops(
            in: "while !toggle.isHittable && swipes < 6 { app.swipeUp(); swipes += 1 }") == 1)
        #expect(Self.handRolledScrollLoops(in: """
                while !album.exists && albumSwipes < 4 {
                    app.swipeUp()
                    albumSwipes += 1
                }
        """) == 1)
        // The shared helper itself is no violation.
        #expect(Self.handRolledScrollLoops(
            in: "for _ in 0..<swipes { app.swipeUp() }") == 0)
    }

    /// Blind waits on the seed book. NOTE the collapse eats the spaces INSIDE
    /// the string literal too, so the needle is the spaceless form. That is
    /// what the proof run below pins down.
    static func blindSeedBookWaits(in text: String) -> Int {
        let collapsed = text.components(separatedBy: .whitespacesAndNewlines).joined()
        return collapsed.components(
            separatedBy: #"staticTexts["SeedBookOne"].waitForExistence"#).count - 1
    }

    static func appBuildSites(in text: String) -> Int {
        let collapsed = text.components(separatedBy: .whitespacesAndNewlines).joined()
        return collapsed.components(separatedBy: "XCUIApplication()").count - 1
    }

    /// The start precondition belongs in `launchSeeded`. One place, not
    /// twelve copies, and none that bets on an element below the fold.
    @Test("the start precondition appears exactly once, in the shared start", .needsTheUITests)
    func launchPreconditionLivesInLaunchSeeded() throws {
        let text = try Self.journeyText()
        #expect(Self.blindSeedBookWaits(in: text) == 0,
                "a journey bets on the seed book being in the first viewport again")
        #expect(text.contains(#"app.buttons["open-settings"].firstMatch.waitForExistence"#),
                "the shared launch lost its precondition")
    }

    /// Proof run on the form that shipped. Twelve times, word for word.
    @Test("the precondition fence catches the shipped form")
    func preconditionFenceCatchesTheShippedShape() {
        #expect(Self.blindSeedBookWaits(
            in: #"XCTAssertTrue(app.staticTexts["Seed Book One"].waitForExistence(timeout: 10))"#) == 1)
        // The multi-line variant with a message counted too.
        #expect(Self.blindSeedBookWaits(in: """
                XCTAssertTrue(app.staticTexts["Seed Book One"].waitForExistence(timeout: 20),
                              "the seeded library must render")
        """) == 1)
        // Scrolling to the book is exactly what the fence wants instead.
        #expect(Self.blindSeedBookWaits(
            in: #"XCTAssertTrue(waitScrollingTo(app, text: "Seed Book One"))"#) == 0)
    }

    /// Exactly ONE place may build the app. The shared `launch`. Everything
    /// else forgot the foreground wait once already, which is why the radio
    /// journeys tapped into a launch animation.
    @Test("only the shared start launches the app", .needsTheUITests)
    func journeysLaunchThroughTheSharedEntry() throws {
        let builds = Self.appBuildSites(in: try Self.journeyText())
        #expect(builds == 1, "a journey builds the app itself again (\(builds) places)")
    }

    /// Proof run on the form that shipped: thirteen journeys built their own
    /// app, two of them without ever waiting for the foreground.
    @Test("the start fence catches the shipped form")
    func launchFenceCatchesTheShippedShape() {
        #expect(Self.appBuildSites(in: """
                let app = XCUIApplication()
                app.launchArguments += ["-uitest", "-radioEnabled", "1"]
                app.launch()
                app.buttons["tab-radio"].firstMatch.tap()
        """) == 1)
        #expect(Self.appBuildSites(in: """
                var app = XCUIApplication()
                app.launch()
                app = XCUIApplication()
                app.launch()
        """) == 2)
        #expect(Self.appBuildSites(in: "let app = launchSeeded(extra: [\"-uitest-huge\"])") == 0)
    }

    /// Every back tap that indexes the buttons of all bars at once, and every
    /// own definition of the shared way back.
    static func ownBackSites(in text: String) -> (indexed: Int, helpers: Int) {
        let collapsed = text.components(separatedBy: .whitespacesAndNewlines).joined()
        return (collapsed.components(separatedBy: "navigationBars.buttons.element(boundBy:").count - 1,
                collapsed.components(separatedBy: "funcbackFromPage(").count - 1)
    }

    /// One way back for every journey, `backFromPage`: it knows the side
    /// column, where the system stands the back button outside every bar.
    @Test("the journeys go back over the one shared path", .needsTheUITests)
    func journeysGoBackThroughTheSharedWay() {
        let sites = Self.sourceTexts(in: ["MaerUITests"]).map { Self.ownBackSites(in: $0.text) }
        #expect(sites.count >= 5, "the fence read no journey file: \(sites.count)")
        #expect(sites.map(\.indexed).reduce(0, +) == 0,
                "a journey taps the first button of all bars again instead of backFromPage")
        #expect(sites.map(\.helpers).reduce(0, +) == 1,
                "the way back is defined more than once, or not at all")
    }

    /// Proof run on the forms that shipped: the setup journey's index tap
    /// and a journey's own copy of the helper.
    @Test("the back fence catches the shipped forms")
    func backFenceCatchesTheShippedShapes() {
        #expect(Self.ownBackSites(in: "app.navigationBars.buttons.element(boundBy: 0).tap()").indexed == 1)
        #expect(Self.ownBackSites(in: "private func backFromPage(_ app: XCUIApplication) {").helpers == 1)
        let call = Self.ownBackSites(in: "backFromPage(app)   // area page to the map")
        #expect(call.indexed == 0)
        #expect(call.helpers == 0)
    }
}

// MARK: - The size class is not a caller's question

extension ProjectFileIntegrityTests {
    /// Every place that spans a horizontal tile slot itself instead of asking
    /// the shared `cardRowSlot`. Whitespace-collapsed, so the usual line break
    /// after `.horizontal,` hides nothing.
    static func ownSlotSites(in text: String) -> Int {
        let collapsed = text.components(separatedBy: .whitespacesAndNewlines).joined()
        let pattern = #"\.containerRelativeFrame\(\.horizontal,"#
        let re = try? NSRegularExpression(pattern: pattern)
        return re?.numberOfMatches(in: collapsed,
                                   range: NSRange(collapsed.startIndex..., in: collapsed)) ?? 0
    }

    @Test("only the shared slot spans a tile row", .needsTheSources)
    func cardRowsAskTheSharedSlot() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
        let sources = SourceTree.files(under: root.appendingPathComponent("Sources"))
            .filter { $0.pathExtension == "swift" }
        #expect(!sources.isEmpty)
        var offenders: [String] = []
        for file in sources where file.lastPathComponent != "TabContentLayout.swift" {
            if Self.ownSlotSites(in: try SourceTree.text(file)) > 0 {
                offenders.append(file.lastPathComponent)
            }
        }
        #expect(offenders.isEmpty,
                "these surfaces span the tile slot themselves: \(offenders)")
    }

    /// Proof run on the shape that shipped: fifteen places passed the literal
    /// `false`, which on an iPad meant full width ÷ 3.
    @Test("the slot fence catches the shipped form")
    func slotFenceCatchesTheShippedShape() {
        #expect(Self.ownSlotSites(in: """
                    .containerRelativeFrame(.horizontal,
                        count: CardMetrics.recommendationColumns(regularWidth: false),
                        spacing: 14)
        """) == 1)
        // The honest variant is a violation too: it copies the slot, and the
        // next copy drifts again.
        #expect(Self.ownSlotSites(in:
            ".containerRelativeFrame(.horizontal, count: 6, span: 1, spacing: 12)") == 1)
        #expect(Self.ownSlotSites(in: ".cardRowSlot(spacing: 14)") == 0)
    }

    // MARK: - Playlists: one way in, one place of creation

    /// Every source file, so a sweep sees the whole class instead of the
    /// files someone remembered.
    /// Through the one walk, so a run without the sources is red here
    /// unless the case's head skips it.
    static func sourceFiles(sourceLocation: SourceLocation = #_sourceLocation) -> [URL] {
        SourceTree.files(under: SourceTree.root.appendingPathComponent("Sources"), sourceLocation: sourceLocation)
            .filter { $0.pathExtension == "swift" }
    }

    /// The surfaces that used to carry their own way into the playlists: a
    /// server-only sheet with its own binding, a device-only menu, a target
    /// type per call site. Statement-based, because the calls span lines.
    static func ownPlaylistRoutes(in text: String) -> Int {
        let collapsed = text.components(separatedBy: .whitespacesAndNewlines).joined()
        return ["MaerPlaylistMenu(", "AddToPlaylistTarget(", ".addToPlaylistSheet(",
                "MaerPlaylistPresenter."]
            .reduce(0) { $0 + collapsed.components(separatedBy: $1).count - 1 }
    }

    @Test("no surface keeps its own playlist path", .needsTheSources)
    func playlistRoutesAreShared() throws {
        var offenders: [String] = []
        for file in Self.sourceFiles() {
            if Self.ownPlaylistRoutes(in: try SourceTree.text(file)) > 0 {
                offenders.append(file.lastPathComponent)
            }
        }
        #expect(offenders.isEmpty,
                "these surfaces carry their own playlist route again: \(offenders)")
    }

    /// Proof run on the three shapes that shipped. The server-only sheet, its
    /// target type and the device-only menu.
    @Test("the playlist-path fence catches the shipped forms")
    func playlistRouteFenceCatchesTheShippedShapes() {
        #expect(Self.ownPlaylistRoutes(in: """
                    MaerPlaylistMenu(itemId: item.id,
                                     knownTitles: [item.id: item.title])
        """) == 1)
        #expect(Self.ownPlaylistRoutes(
            in: "addTarget = AddToPlaylistTarget(itemId: music.itemId(songId: songId))") == 1)
        #expect(Self.ownPlaylistRoutes(in: ".addToPlaylistSheet(target: $addTarget)") == 1)
        // The shared action is no violation.
        #expect(Self.ownPlaylistRoutes(
            in: "AddToPlaylistButton(itemId: item.id, knownTitles: [item.id: item.title])") == 0)
    }

    /// A list is created in ONE place. Four dialogs used to do it, and which
    /// world you landed in depended on which one you found.
    static func directListCreations(in text: String) -> Int {
        let collapsed = text.components(separatedBy: .whitespacesAndNewlines).joined()
        return ["MaerPlaylists.shared.create(", "musicProvider.createPlaylist("]
            .reduce(0) { $0 + collapsed.components(separatedBy: $1).count - 1 }
    }

    @Test("creation happens in exactly one place", .needsTheSources)
    func creatingHappensInOnePlace() throws {
        var offenders: [String] = []
        for file in Self.sourceFiles() where file.lastPathComponent != "AddToPlaylistSheet.swift" {
            if Self.directListCreations(in: try SourceTree.text(file)) > 0 {
                offenders.append(file.lastPathComponent)
            }
        }
        #expect(offenders.isEmpty,
                "these surfaces create a playlist past the one dialog: \(offenders)")
    }

    /// Proof run: both worlds' shipped create calls are caught, the routing
    /// through the shared dialog is not.
    @Test("the creation fence catches the shipped forms")
    func creationFenceCatchesTheShippedShapes() {
        #expect(Self.directListCreations(
            in: "MaerPlaylists.shared.create(name: name, itemIds: PlayQueue.shared.ids)") == 1)
        #expect(Self.directListCreations(in: """
                    _ = try? await AppSession.shared.musicProvider.createPlaylist(name: name)
        """) == 1)
        #expect(Self.directListCreations(
            in: "PlaylistPresenter.shared.askToCreate(place: .device, host: playlistHost)") == 0)
    }

    // MARK: - Feed requests never go out in plain text

    /// A feed request built straight from a stored/directory address, past
    /// the one rule that raises it (`PodcastFeedAddress`). Statement-based,
    /// because the guards span lines.
    static func rawFeedRequestSites(in text: String) -> Int {
        let collapsed = text.components(separatedBy: .whitespacesAndNewlines).joined()
        return ["URL(string:feedURL)", "URL(string:show.feedURL)", "URL(string:urlString)"]
            .reduce(0) { $0 + collapsed.components(separatedBy: $1).count - 1 }
    }

    @Test("no feed request builds its address itself", .needsTheSources)
    func feedRequestsAskTheSharedAddress() throws {
        var offenders: [String] = []
        for file in Self.sourceFiles() where file.lastPathComponent != "PodcastFeedAddress.swift" {
            if Self.rawFeedRequestSites(in: try SourceTree.text(file)) > 0 {
                offenders.append(file.lastPathComponent)
            }
        }
        #expect(offenders.isEmpty,
                "these surfaces build a feed request URL themselves: \(offenders)")
    }

    /// Proof run on the three shapes that shipped. The preview, the refresh
    /// loop and the artwork probe each built their own URL.
    @Test("the feed-address fence catches the shipped forms")
    func feedAddressFenceCatchesTheShippedShapes() {
        #expect(Self.rawFeedRequestSites(
            in: "guard let url = URL(string: feedURL) else { failed = true; return }") == 1)
        #expect(Self.rawFeedRequestSites(in: """
                    if let url = URL(string: show.feedURL),
                       let fresh = await Self.fetchAndParse(feedURL: url) {
        """) == 1)
        // The shared rule is no violation.
        #expect(Self.rawFeedRequestSites(
            in: "guard let url = PodcastFeedAddress.requestURL(feedURL) else { return nil }") == 0)
    }

    // MARK: - Listening-state invariant: no path removes a state without replacement

    /// A raw removal of a progress key. The whole weekend's error family came
    /// from exactly one such line: the sync deleted the local witness after
    /// pushing, so a downloaded book had no local truth at all and started at
    /// zero whenever the server was missing, late or empty. Replacing is
    /// allowed, removing is not. Except for the ONE named user intent inside
    /// the stock itself.
    /// Removals are counted by the SAME resolver as every other access. The
    /// literal version missed `removeObject(forKey: oldKey)` for exactly the
    /// reason the read half missed its twelve.
    static func rawProgressRemovals(in text: String) -> Int {
        Self.rawProgressAccesses(in: text, operations: "removeObject")
    }

    /// The other half of ownership: nobody TOUCHES the raw keys. Reading,
    /// writing, asking whether they exist, or removing them.
    ///
    /// **This fence had a hole and it was the same class it guards against.**
    /// The first version searched the LITERAL
    /// `array(forKey:AppStorageKeys.localPosition(`, so every access through a
    /// key variable (`let key = AppStorageKeys.localPosition(id)` … then
    /// `forKey: key`) walked straight past it. And most sites are written
    /// that way. It also did not know `object(forKey:)`, the existence check.
    /// Twelve accesses stood in the tree while it reported green. So it now
    /// RESOLVES the key variables of each file first, like a measurement
    /// would, instead of trusting one spelling.
    static func rawProgressAccesses(in text: String,
                                    operations: String = "array|object|set|removeObject") -> Int {
        // 1. Which local names hold a progress key in THIS file?
        var keyVars: Set<String> = []
        let varPattern = #"\b(?:let|var)\s+(\w+)\s*=\s*AppStorageKeys\.(?:localPosition|flushedPosition)\("#
        if let re = try? NSRegularExpression(pattern: varPattern) {
            let ns = text as NSString
            for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
                keyVars.insert(ns.substring(with: m.range(at: 1)))
            }
        }
        // 2. Every store operation, direct or through one of those names.
        let ops = "(?:" + operations + ")"
        var patterns = [ops + #"\([^()]*forKey:\s*AppStorageKeys\.(?:localPosition|flushedPosition)\("#]
        if !keyVars.isEmpty {
            let names = keyVars.map { NSRegularExpression.escapedPattern(for: $0) }.joined(separator: "|")
            patterns.append(ops + #"\([^()]*forKey:\s*("# + names + #")\b"#)
        }
        var count = 0
        for pattern in patterns {
            guard let re = try? NSRegularExpression(pattern: pattern) else { continue }
            count += re.numberOfMatches(in: text, range: NSRange(text.startIndex..., in: text))
        }
        return count
    }

    /// The third indirection, found only because removing the twelve exposed
    /// it: a computed property that HANDS OUT a key
    /// (`var localPositionKey: String? { AppStorageKeys.localPosition(id) }`).
    /// It lived in one file and was used in another, so no per-file resolver
    /// could ever see it. The answer is not a cleverer resolver but a closed
    /// door: outside the stock, nobody builds a progress key at all.
    static func progressKeyBuilders(in text: String) -> Int {
        let collapsed = text.components(separatedBy: .whitespacesAndNewlines).joined()
        return ["AppStorageKeys.localPosition(", "AppStorageKeys.flushedPosition("]
            .reduce(0) { $0 + collapsed.components(separatedBy: $1).count - 1 }
    }

    @Test("outside the stock nobody builds a progress key", .needsTheSources)
    func onlyTheStockBuildsProgressKeys() throws {
        var offenders: [String] = []
        for file in Self.sourceFiles()
        where !["ListeningStore.swift", "AppStorageKeys.swift"].contains(file.lastPathComponent) {
            if Self.progressKeyBuilders(in: try SourceTree.text(file)) > 0 {
                offenders.append(file.lastPathComponent)
            }
        }
        #expect(offenders.isEmpty,
                "these files build a progress key outside the stock: \\(offenders)")
    }

    /// Proof run: the shipped key export, and a plain build.
    @Test("the key fence catches the shipped hand-off")
    func keyFenceCatchesTheShippedExport() {
        #expect(Self.progressKeyBuilders(in: """
                    var localPositionKey: String? {
                        item.map { AppStorageKeys.localPosition($0.id) }
                    }
        """) == 1)
        #expect(Self.progressKeyBuilders(
            in: "let key = AppStorageKeys.flushedPosition(item.id)") == 1)
        #expect(Self.progressKeyBuilders(in: "ListeningStore.mark(item.id)") == 0)
    }

    @Test("no surface touches the progress keys itself", .needsTheSources)
    func everySurfaceAsksTheStock() throws {
        var offenders: [String] = []
        for file in Self.sourceFiles()
        where !["ListeningStore.swift", "AppStorageKeys.swift"].contains(file.lastPathComponent) {
            if Self.rawProgressAccesses(in: try SourceTree.text(file)) > 0 {
                offenders.append(file.lastPathComponent)
            }
        }
        #expect(offenders.isEmpty,
                "these surfaces touch the progress keys themselves: \\(offenders)")
    }

    /// Proof run on all THREE shipped forms. The one the old fence caught,
    /// and the two it was blind to.
    @Test("the access fence catches all three shipped forms")
    func accessFenceCatchesAllThreeShapes() {
        // 1. direct. The only shape the first version knew.
        #expect(Self.rawProgressAccesses(in: """
                    let saved = UserDefaults.standard.array(
                        forKey: AppStorageKeys.localPosition(item.id)) as? [Double]
        """) == 1)
        // 2. through a key variable. Twelve sites, all invisible before.
        #expect(Self.rawProgressAccesses(in: """
                    let oldKey = AppStorageKeys.localPosition(old)
                    guard let value = d.array(forKey: oldKey) else { return }
                    d.removeObject(forKey: oldKey)
        """) == 2)
        // 3. the existence check, which it did not know at all.
        #expect(Self.rawProgressAccesses(
            in: "defaults.object(forKey: AppStorageKeys.localPosition(guid)) == nil") == 1)
        // Going through the stock is no violation. It is the point.
        #expect(Self.rawProgressAccesses(in: "ListeningStore.backup(item.id, in: defaults)") == 0)
        #expect(Self.rawProgressAccesses(in: "ListeningStore.hasStand(guid, in: defaults)") == 0)
    }

    /// The invariant's first half: playback writes locally for EVERY class.
    /// The ticker is class-blind by construction. The moment a call-site
    /// condition appears around it, one class loses its local truth again, and
    /// that asymmetry is where the whole null-start family came from.
    @Test("the seconds writer knows no class exception", .needsTheSources)
    func theTickerWritesForEveryClass() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
        let text = try String(contentsOf: root.appendingPathComponent(
            "Sources/ViewModels/PlayerViewModel.swift"), encoding: .utf8)
        let collapsed = text.components(separatedBy: .whitespacesAndNewlines).joined()
        #expect(collapsed.contains("ListeningStore.record("),
                "der Ticker schreibt nicht mehr in den Bestand")
        // The class question is answered INSIDE the stock (a live stream keeps
        // no position); a second answer at the call site would drift from it.
        for smell in ["hasPrefix(\"li_\")", "hasPrefix(\"local:\")",
                      "ListeningClasses.keepsPosition"] {
            #expect(!collapsed.contains(smell + "),ListeningStore.record"),
                    "die Klassenfrage wird an der Aufrufstelle zweitbeantwortet")
        }
    }

    @Test("no sync path removes a listening state without replacement", .needsTheSources)
    func noPathRemovesAListeningState() throws {
        var offenders: [String] = []
        for file in Self.sourceFiles() where file.lastPathComponent != "ListeningStore.swift" {
            if Self.rawProgressRemovals(in: try SourceTree.text(file)) > 0 {
                offenders.append(file.lastPathComponent)
            }
        }
        #expect(offenders.isEmpty,
                "these paths remove a listening state instead of replacing it: \(offenders)")
    }

    /// Proof run on the shipped shapes. The sync deletion that caused the
    /// null start, and the re-keying that overwrote a newer stand.
    @Test("the invariant fence catches the shipped forms")
    func invariantFenceCatchesTheShippedShapes() {
        #expect(Self.rawProgressRemovals(
            in: "UserDefaults.standard.removeObject(forKey: AppStorageKeys.localPosition(id))") == 1)
        #expect(Self.rawProgressRemovals(in: """
                    d.removeObject(
                        forKey: AppStorageKeys.flushedPosition(item.id))
        """) == 1)
        // Going through the stock is no violation. It is the point.
        #expect(Self.rawProgressRemovals(in: "ListeningStore.forgetUserDeleted(id)") == 0)
        #expect(Self.rawProgressRemovals(in: "ListeningStore.clearBackup(item.id)") == 0)
    }

    // MARK: - Stamp rule: a fixed format needs a fixed locale

    /// A `DateFormatter` with a fixed `dateFormat` but no fixed locale. Under a
    /// non-Gregorian calendar (selectable in iOS settings) the same instant
    /// formats as a different year. And where the result is STORED or
    /// COMPARED, that is a silent data split, not a cosmetic issue.
    ///
    /// `ISO8601DateFormatter` is deliberately not covered: it takes no locale
    /// and reads the offset from the string, which is exactly what the rule
    /// asks for.
    static func localeLessFixedFormats(in text: String) -> Int {
        var count = 0
        var search = text.startIndex
        while let hit = text.range(of: "DateFormatter()", range: search..<text.endIndex) {
            search = hit.upperBound
            // ISO8601DateFormatter() also ends in "DateFormatter()". Skip it.
            let isoStart = text.index(hit.lowerBound, offsetBy: -7, limitedBy: text.startIndex)
            if let isoStart, text[isoStart..<hit.lowerBound] == "ISO8601" { continue }
            let windowEnd = text.index(hit.upperBound, offsetBy: 400,
                                       limitedBy: text.endIndex) ?? text.endIndex
            let block = String(text[hit.upperBound..<windowEnd])
            guard block.contains("dateFormat") else { continue }
            if !block.contains("en_US_POSIX") { count += 1 }
        }
        return count
    }

    @Test("no fixed date format without a fixed locale", .needsTheSources)
    func fixedFormatsCarryAFixedLocale() throws {
        var offenders: [String] = []
        for file in Self.sourceFiles() {
            if Self.localeLessFixedFormats(in: try SourceTree.text(file)) > 0 {
                offenders.append(file.lastPathComponent)
            }
        }
        #expect(offenders.isEmpty,
                "these formatters pin a format but not a calendar: \(offenders)")
    }

    /// Proof run on the two shipped shapes. The listening statistics, whose
    /// day string is a STORED KEY, and the catalogue air-date parse.
    @Test("the locale fence catches the shipped forms")
    func localeFenceCatchesTheShippedShapes() {
        #expect(Self.localeLessFixedFormats(in: """
                let formatter = DateFormatter()
                formatter.dateFormat = "yyyy-MM-dd"
        """) == 1)
        #expect(Self.localeLessFixedFormats(in: """
                let iso = DateFormatter()
                iso.dateFormat = "yyyy-MM-dd"
                iso.timeZone = TimeZone(identifier: "UTC")
        """) == 1)
        // Fixed locale present, and the zone-free ISO parser, are both fine.
        #expect(Self.localeLessFixedFormats(in: """
                let f = DateFormatter()
                f.locale = Locale(identifier: "en_US_POSIX")
                f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        """) == 0)
        #expect(Self.localeLessFixedFormats(in: "let f = ISO8601DateFormatter()") == 0)
    }

    // MARK: - Settings keys live in ONE place

    /// A raw string inside `@AppStorage`. The keys live in `AppStorageKeys`;
    /// a literal beside them is the drift a rename breaks silently. Measured
    /// on `podcastAutoSaveOnPlay`, which existed as a constant AND as a
    /// literal in the same feature.
    static func rawStorageKeyLiterals(in text: String) -> Int {
        let collapsed = text.components(separatedBy: .whitespacesAndNewlines).joined()
        let pattern = #"@AppStorage\(""#
        let re = try? NSRegularExpression(pattern: pattern)
        return re?.numberOfMatches(in: collapsed,
                                   range: NSRange(collapsed.startIndex..., in: collapsed)) ?? 0
    }

    @Test("no settings key stands as a raw string in the tree", .needsTheSources)
    func storageKeysComeFromTheOnePlace() throws {
        var offenders: [String] = []
        for file in Self.sourceFiles() {
            if Self.rawStorageKeyLiterals(in: try SourceTree.text(file)) > 0 {
                offenders.append(file.lastPathComponent)
            }
        }
        #expect(offenders.isEmpty,
                "these surfaces spell a settings key themselves: \\(offenders)")
    }

    /// Proof run on the shipped form. The literal that stood next to its own
    /// constant, and the correct spelling beside it.
    @Test("the key fence catches the shipped form")
    func storageKeyFenceCatchesTheShippedShape() {
        #expect(Self.rawStorageKeyLiterals(
            in: #"@AppStorage("podcastAutoSaveOnPlay") private var autoSaveOnPlay = true"#) == 1)
        #expect(Self.rawStorageKeyLiterals(
            in: "@AppStorage(AppStorageKeys.podcastAutoSaveOnPlay) private var x = true") == 0)
    }

    // MARK: - A field on a stored type is a silent migration

    /// A decode whose BYTES come from a local store. File, UserDefaults, the
    /// key-value store, the app group. That is the cut between "persisted" and
    /// "transient", and it is anchored on the DATA SOURCE rather than on a list
    /// of type names: a list in the repo goes stale, a data source does not.
    ///
    /// Network responses are deliberately out. A decode failure there is a
    /// visible network error with a retry; nothing stored is lost.
    ///
    /// A comment never names a source: the lines of comments are left out
    /// before the reading. A pure reader (`read(data:)`) has its bytes from
    /// its caller: its decode counts when a call of it in the same file reads
    /// a local source.
    static func persistedDecodes(in text: String) -> [(line: Int, type: String)] {
        let lines = SyncContractFenceTests.stripped(text).components(separatedBy: "\n")
        let localSources = ["Data(contentsOf", ".data(forKey", "UserDefaults",
                            "NSUbiquitousKeyValueStore", "containerURL"]
        func readsLocally(around index: Int) -> Bool {
            let window = lines[max(0, index - 6)...min(lines.count - 1, index + 1)].joined(separator: "\n")
            return localSources.contains(where: window.contains)
        }
        var out: [(Int, String)] = []
        for (index, line) in lines.enumerated() {
            // The one reader of the files of the app group decodes the type
            // it is handed (`AppGroupFile.read`, `readFile`); the type stands
            // at its call, and the file is local by definition.
            for door in ["AppGroupFile.readFile(", "AppGroupFile.read("] {
                guard let range = line.range(of: door) else { continue }
                let name = line[range.upperBound...].prefix { $0.isLetter || $0.isNumber || $0 == "_" }
                if let first = name.first, first.isUppercase { out.append((index + 1, String(name))) }
            }
            guard let range = line.range(of: "decode(") else { continue }
            let tail = line[range.upperBound...]
            let name = tail.drop { "[ ".contains($0) }.prefix { $0.isLetter || $0.isNumber || $0 == "_" }
            // A type, not a generic helper's parameter (`decode(type, from:)`)
            // or an image's bytes (`decode(data)`).
            guard let first = name.first, first.isUppercase else { continue }
            if readsLocally(around: index) || Self.calledFromLocalSource(lines, decodeAt: index, readsLocally: readsLocally) {
                out.append((index + 1, String(name)))
            }
        }
        return out
    }

    /// Whether the function around the decode at `decodeAt` is called in the
    /// same text where a local source is read.
    private static func calledFromLocalSource(_ lines: [String], decodeAt: Int,
                                              readsLocally: (Int) -> Bool) -> Bool {
        guard let head = lines[...decodeAt].lastIndex(where: { $0.contains("func ") }),
              let funcRange = lines[head].range(of: "func ") else { return false }
        let name = lines[head][funcRange.upperBound...].prefix { $0.isLetter || $0.isNumber || $0 == "_" }
        guard !name.isEmpty else { return false }
        for (index, line) in lines.enumerated() where index != head && line.contains("\(name)(") && !line.contains("func \(name)(") {
            if readsLocally(index) { return true }
        }
        return false
    }

    /// A decode that falls back to an EMPTY value and whose holder writes that
    /// value back is how a read error becomes permanent loss. The file is
    /// overwritten with the emptiness. This is the shape worth naming; the
    /// fence only counts it, the report ranks it.
    @Test("stored types are inventoried, so that a new field costs no history", .needsTheSources)
    func persistedTypesAreKnown() throws {
        var found: Set<String> = []
        for file in Self.sourceFiles() {
            let text = try SourceTree.text(file)
            for hit in Self.persistedDecodes(in: text) { found.insert(hit.type) }
        }
        // A RATCHET at the measured count of distinct TYPES. Not of call
        // sites, which is what it counted first. The fence caught the
        // difference itself: adding a second READ of an already-persisted type
        // is harmless, while a new TYPE is the decision worth noticing, because
        // adding a field to it is a migration that can cost a history without
        // producing a single error. 9, measured: the stores that moved into
        // the rows left this count, and a ratchet above the count lets that
        // many new types in unseen. The ninth is `Value` of `CarrierRows`:
        // the move reads a key per title in the form it had in the defaults
        // (the bookmarks as JSON), once, with its witness on that old form
        // (`ItemRowsTests.theKeysPerTitleMove`). The tenth is
        // `SongCoverArtMemo`, the cover id each server song names, with its
        // hand-written decoder and its witness on other forms
        // (`SongCoverArtMemoTests.aKeptMemoryOfAnotherFormReads`). The
        // eleventh is `ContinueRows`, the rows of the large and medium
        // Continue widget, rewritten whole by every home pass, with a
        // decoder that leaves out a row of another form and its witness
        // (`ContinueBySourceTests.aRowOfAnotherFormIsLeftOut`). The twelfth
        // is `Snapshot` of `HeldNotes`, the hold of a log whose hand-over to
        // an account waits, kept on the disk since 07.12.2026, with a decoder
        // that reads a missing key as none and leaves out a waiting entry of
        // another form, and its witness
        // (`HeldNotesTests.aHoldOfAnotherFormReads`).
        let drift = StockDrift.total(found.count, stock: 12)
        #expect(drift == nil,
                "ein neuer gespeicherter Typ — er braucht einen handgeschriebenen Dekodierer und einen Testfall auf seine Altform, oder der Bestand liegt ueber der Zaehlung (\(drift ?? "")): \(found.sorted())")
    }

    @Test("the persistence fence separates storage from network response")
    func persistedFenceSeparatesStoreFromNetwork() {
        let store = """
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([Entry].self, from: data) else { return }
        """
        #expect(Self.persistedDecodes(in: store).map(\.type) == ["Entry"])

        let defaults = """
        guard let data = UserDefaults.standard.data(forKey: opsKey),
              let ops = try? JSONDecoder().decode([Operation].self, from: data) else { return [] }
        """
        #expect(Self.persistedDecodes(in: defaults).map(\.type) == ["Operation"])

        // A network response is NO storage. Otherwise the fence catches 30 DTOs
        // and is switched off after two weeks.
        let network = """
        let (data, _) = try await URLSession.shared.data(from: url)
        let response = try JSONDecoder().decode(SearchResponse.self, from: data)
        """
        #expect(Self.persistedDecodes(in: network).isEmpty)
    }

    @Test("the persistence fence follows a pure reader to its caller, and a comment never names a source")
    func persistedFenceFollowsPureReaders() {
        // A pure reader whose bytes the file reads further down: stored.
        let pure = """
        static func read(data: Data?) -> Read {
            guard let data else { return .absent }
            return .rows(try JSONDecoder().decode(ContinueRows.self, from: data))
        }
        static func other() {}
        static func more() {}
        static func readFile() -> Read {
            guard let url else { return .absent }
            return read(data: try Data(contentsOf: url))
        }
        """
        #expect(Self.persistedDecodes(in: pure).map(\.type) == ["ContinueRows"], "the pure reader fell out of the count")
        // A comment naming a source over a decode of a response: not stored.
        let comment = """
        /// Unlike the file (`Data(contentsOf:)`), this is the server's answer.
        let response = try JSONDecoder().decode(SearchResponse.self, from: data)
        """
        #expect(Self.persistedDecodes(in: comment).isEmpty, "a comment counted as a source")
    }

    // MARK: - Resolving is not listening

    /// The body of every `fetchItemDetail`, brace-exact. A character window
    /// would read past the closing brace into the next function. The same
    /// mistake this file already made once with a 300-character window.
    static func detailFetchBodies(in text: String) -> [String] {
        var bodies: [String] = []
        var search = text.startIndex
        while let head = text.range(of: "func fetchItemDetail(", range: search..<text.endIndex) {
            guard let open = text.range(of: "{", range: head.upperBound..<text.endIndex) else { break }
            var depth = 0
            var index = open.lowerBound
            var end: String.Index?
            while index < text.endIndex {
                let character = text[index]
                if character == "{" { depth += 1 }
                if character == "}" {
                    depth -= 1
                    if depth == 0 { end = index; break }
                }
                index = text.index(after: index)
            }
            guard let end else { break }
            bodies.append(String(text[open.upperBound..<end]))
            search = end
        }
        return bodies
    }

    /// Resolving an item is not listening to it. The same resolution serves the
    /// bounded server check, the sync refresh and the restore after an app
    /// start. A statistic booked there counts launches, not plays.
    static func bookingsInsideDetailFetch(in text: String) -> Int {
        detailFetchBodies(in: text).reduce(0) { total, body in
            total + ["recordPlay", "recordRecent", "notePlaybackStarted"]
                .reduce(0) { $0 + body.components(separatedBy: $1).count - 1 }
        }
    }

    @Test("no counting in a resolution function", .needsTheSources)
    func resolvingNeverCounts() throws {
        var offenders: [String] = []
        for file in Self.sourceFiles() {
            if Self.bookingsInsideDetailFetch(in: try SourceTree.text(file)) > 0 {
                offenders.append(file.lastPathComponent)
            }
        }
        #expect(offenders.isEmpty,
                "these sources book a play while merely resolving an item: \(offenders)")
    }

    /// Proof run on the shipped form. The two calls that really stood in
    /// `RadioProvider.fetchItemDetail`, and the booking beside it that is fine.
    @Test("the count fence catches the shipped form and ends at the parenthesis")
    func bookingFenceCatchesTheShippedShape() {
        let shipped = """
        func fetchItemDetail(itemId: String) async throws -> LibraryItemDetail {
            guard let station = RadioStore.station(forId: itemId) else { throw URLError(.badURL) }
            RadioStore.recordRecent(station)
            RadioStore.recordPlay(station)
            return LibraryItemDetail(id: station.id)
        }

        func notePlaybackStarted(itemId: String) {
            RadioStore.recordPlay(station)
        }
        """
        #expect(Self.bookingsInsideDetailFetch(in: shipped) == 2,
                "beide Buchungen im Rumpf — und die daneben zaehlt NICHT mit")
        #expect(Self.detailFetchBodies(in: shipped).count == 1)
        let fixed = """
        func fetchItemDetail(itemId: String) async throws -> LibraryItemDetail {
            guard let station = RadioStore.station(forId: itemId) else { throw URLError(.badURL) }
            return LibraryItemDetail(id: station.id)
        }
        """
        #expect(Self.bookingsInsideDetailFetch(in: fixed) == 0)
    }

    // MARK: - The content type is no longer an answer giver

    /// Every shape in which the old single content type could still be ASKED.
    /// The pair replaced it as the answer; a surface that reads the stored
    /// string again would be a second source of truth for one decision, which
    /// is the class this project keeps closing.
    static func legacyContentTypeReads(in text: String) -> Int {
        ["subsonicIsAudiobooksValue",
         "subsonicContentType",
         "string(forKey: \"subsonicContentType\")"]
            .reduce(0) { $0 + text.components(separatedBy: $1).count - 1 }
    }

    @Test("only the storage itself still queries the old content type", .needsTheSources)
    func legacyContentTypeIsNotAnAnswer() throws {
        var offenders: [String] = []
        for file in Self.sourceFiles() {
            // The stock itself, and the choice-family CATALOG that classifies
            // every stored key by name. Naming a key is not asking it.
            if ["AppStorageKeys.swift", "UserChoiceSync.swift"]
                .contains(file.lastPathComponent) { continue }
            if Self.legacyContentTypeReads(in: try SourceTree.text(file)) > 0 {
                offenders.append(file.lastPathComponent)
            }
        }
        #expect(offenders.isEmpty,
                "these surfaces still ask the old content type: \(offenders)")
    }

    /// A fence that only ever reports 0 proves nothing. This one is measured
    /// against the shapes that REALLY stood in the tree before the pair became
    /// the answer, one per read site.
    @Test("the content-type fence catches the three shipped read sites")
    func legacyContentTypeFenceCatchesTheShippedShapes() {
        #expect(Self.legacyContentTypeReads(
            in: "let subsonicServesMusic = AppStorageKeys.subsonicActive && !AppStorageKeys.subsonicIsAudiobooksValue") == 1)
        #expect(Self.legacyContentTypeReads(
            in: "var mediaType: MediaType { AppStorageKeys.subsonicIsAudiobooksValue ? .audiobooks : .music }") == 1)
        #expect(Self.legacyContentTypeReads(
            in: "tabEnabled: subsonicIsAudiobooksValue ? audiobooksTabEnabledValue : musicTabEnabledValue,") == 1)
        #expect(Self.legacyContentTypeReads(
            in: "let modes = AppStorageKeys.subsonicModes") == 0)
    }

    /// One source, one type was only ever right while every source had exactly
    /// one library. The single-valued form must not come back through a new
    /// provider that copies an old one.
    /// TWO meanings of one name lived in this tree: the provider's content type
    /// (the enum) and Audiobookshelf's own library field (a String, "book" /
    /// "podcast"). The enum meaning is now always spelled `mediaTypes` or
    /// carried as `for type:`; the bare name belongs to the String layer alone.
    /// A new enum-typed `mediaType` would put the confusion straight back.
    static func ambiguousMediaTypeNames(in text: String) -> Int {
        ["mediaType: MediaType", "mediaType == .", "mediaType ?? ."]
            .reduce(0) { $0 + text.components(separatedBy: $1).count - 1 }
    }

    @Test("the name mediaType belongs to the string level, not to the enumeration type", .needsTheSources)
    func mediaTypeNameIsNotAmbiguous() throws {
        var offenders: [String] = []
        for file in Self.sourceFiles() {
            if Self.ambiguousMediaTypeNames(in: try SourceTree.text(file)) > 0 {
                offenders.append(file.lastPathComponent)
            }
        }
        #expect(offenders.isEmpty,
                "these files spell the enum meaning with the String layer's name: \(offenders)")
    }

    @Test("the name fence catches the shipped forms")
    func ambiguityFenceCatchesTheShippedShapes() {
        #expect(Self.ambiguousMediaTypeNames(
            in: "    var mediaType: MediaType { .radio }") == 1)
        #expect(Self.ambiguousMediaTypeNames(
            in: "where provider.mediaType == .audiobooks && provider.isAvailable {") == 1)
        // The STRING level stays untouched. It may keep the name.
        #expect(Self.ambiguousMediaTypeNames(in: "    var mediaType: String? = nil") == 0)
        #expect(Self.ambiguousMediaTypeNames(
            in: #"return libs.filter { ($0.mediaType ?? "book") == "book" }"#) == 0)
        #expect(Self.ambiguousMediaTypeNames(
            in: "func fetchLibraryItems(for type: MediaType) async throws -> [LibraryItem]") == 0)
    }

    @Test("no provider still hands out its type as a single value", .needsTheSources)
    func providersAnswerWithASet() throws {
        var offenders: [String] = []
        for file in Self.sourceFiles() {
            let text = try SourceTree.text(file)
            if text.contains("var mediaType: MediaType {") { offenders.append(file.lastPathComponent) }
        }
        #expect(offenders.isEmpty,
                "these providers still answer with ONE type: \(offenders)")
    }
}

// MARK: - The source text speaks without us

extension ProjectFileIntegrityTests {

    /// Walks every shipped Swift file and hands out its text.
    static func sourceTexts(in folders: [String] = ["Sources", "MaerWidgets", "LiveActivityWidget"]) -> [(name: String, text: String)] {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
        var found: [(String, String)] = []
        for folder in folders {
            let dir = root.appendingPathComponent(folder)
            for url in SourceTree.files(under: dir) where url.pathExtension == "swift" {
                guard let text = try? SourceTree.text(url) else { continue }
                found.append((url.lastPathComponent, text))
            }
        }
        return found
    }

    /// The names of the people who build this app appear in exactly one place:
    /// the copyright line. A comment addresses the NEXT reader, and the next
    /// reader does not know us.
    ///
    /// **The search is the one of the README fence, not a second one.** This
    /// fence had its own, word-exact and in one spelling only, so a genitive
    /// and a name in capitals passed here while the other fence caught them.
    /// Two fences that answer the same question must answer it the same way.
    @Test("no person is named in the sources outside the copyright line", .needsTheSources)
    func sourcesNamesNobody() throws {
        let files = Self.sourceTexts()
        #expect(!files.isEmpty, "der Zaun hat keine Quelldatei gelesen, also misst er nichts")
        var offenders: [String] = []
        for (name, text) in files {
            for (number, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
                for hit in PublicReadmeFenceTests.roleNameHits(in: String(line)) {
                    offenders.append("\(name):\(number + 1) \(hit)")
                }
            }
        }
        #expect(offenders.isEmpty, "a person stands where a measurement belongs: \(offenders)")
    }

    /// Order shorthands carry a decision's history compactly, and only for us.
    /// Wikidata property ids (`P18`, `P154`) share the shape and are external
    /// vocabulary, so they are named as exceptions rather than pattern-matched
    /// around.
    static let wikidataProperties = ["P18", "P31", "P154", "P463"]

    @Test("no order shorthand is left in a comment", .needsTheSources)
    func commentsCarryNoOrderShorthands() throws {
        let files = Self.sourceTexts()
        #expect(!files.isEmpty, "der Zaun hat keine Quelldatei gelesen, also misst er nichts")
        var offenders: [String] = []
        for (name, text) in files {
            for (number, comment) in Self.comments(in: text) {
                for hit in Self.orderShorthands(in: comment) {
                    offenders.append("\(name):\(number + 1) \(hit)")
                }
            }
            for (number, hit) in Self.decisionNotesAcrossLines(in: text) {
                offenders.append("\(name):\(number + 1) across lines: \(hit)")
            }
        }
        #expect(offenders.isEmpty, "an order shorthand says nothing to a stranger: \(offenders)")
    }

    /// Every comment of a file with its zero-based line index. Lines inside a
    /// multi-line string literal are content, not comments: the literal opens
    /// on a line ending in three quotes and closes on a line starting with them.
    static func comments(in text: String) -> [(index: Int, comment: String)] {
        var out: [(Int, String)] = []
        var insideString = false
        for (index, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if insideString {
                // The closing line may carry a comment behind the delimiter.
                if trimmed.hasPrefix("\"\"\"") {
                    insideString = false
                    if let comment = commentPart(of: String(trimmed.dropFirst(3))) { out.append((index, comment)) }
                }
                continue
            }
            if trimmed.hasSuffix("\"\"\""), !trimmed.hasPrefix("//") { insideString = true }
            if let comment = commentPart(of: String(line)) { out.append((index, comment)) }
        }
        return out
    }

    /// The comment of a line: everything after the first `//` outside a
    /// string literal, plus the inside of a `/* … */` on the same line. A
    /// comment behind code is read like a comment line; a `//` inside a
    /// string (an address) is not a comment. A raw string (`#"…"#`) ends
    /// only at a quote followed by its own hashes; a lone quote, a backslash
    /// or a `//` inside it is text.
    static func commentPart(of line: String) -> String? {
        var parts: [String] = []
        var inString = false
        var index = line.startIndex
        while index < line.endIndex {
            let character = line[index]
            if !inString, character == "#" {
                let hashes = line[index...].prefix { $0 == "#" }
                let afterHashes = hashes.endIndex
                if afterHashes < line.endIndex, line[afterHashes] == "\"" {
                    let close = "\"" + String(hashes)
                    guard let end = line[line.index(after: afterHashes)...].range(of: close) else { return nil }
                    index = end.upperBound
                    continue
                }
            }
            if inString {
                if character == "\\" {
                    index = line.index(after: index)
                    if index < line.endIndex { index = line.index(after: index) }
                    continue
                }
                if character == "\"" { inString = false }
            } else if character == "\"" {
                inString = true
            } else if line[index...].hasPrefix("//") {
                parts.append(String(line[index...]))
                break
            } else if line[index...].hasPrefix("/*") {
                let rest = line[line.index(index, offsetBy: 2)...]
                guard let close = rest.range(of: "*/") else {
                    parts.append(String(rest))
                    break
                }
                parts.append(String(rest[..<close.lowerBound]))
                index = close.upperBound
                continue
            }
            index = line.index(after: index)
        }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    /// The letter shorthands of findings and orders (`E83`, `TF-9`,
    /// `GT-11`, `F5b-4`, `A27-3`). Outside vocabulary shares the shape and is
    /// named here, each entry read in its line, never matched around.
    static let outsideVocabulary: Set<String> = [
        "P18", "P31", "P154", "P463", "ISO8601", "UTF8", "UTF16", "SHA256", "SHA1", "MD5", "H264", "MP3",
        "HTTP2", "HTTP1", "IPV4", "IPV6", "A12", "A13", "AAC", "C0", "X25519", "HLS", "OPML2", "ID3", "S3",
        "M3U8", "GPL-3", "FNV-1a", "AX1", "AX2", "AX3", "AX4", "AX5", "UTF-8", "SHA-256", "ISO-639-3",
        "SWR1", "SWR3", "SWR4", "WDR-2", "SRF-1", "MP4", "RFC822",
    ]

    /// A slash in front does not hide one: `#51/W1` and `Teil 3/Y4a` stood
    /// in comments while the slash was on the list. A decision's number in
    /// parentheses (`(46-1)`) is one too; a range or a catalog code with
    /// three digits in front (`(128-44)`) is not.
    static func letterShorthands(in comment: String) -> [String] {
        (matches(of: #"(?<![A-Za-z0-9_.-])[A-Z]{1,3}-?[0-9]{1,3}[a-z]?(?:-[0-9]+)?(?![A-Za-z0-9_])"#, in: comment)
            + matches(of: #"(?<=\()[0-9]{1,2}-[0-9]{1,2}(?=\))"#, in: comment)
            // A digit and a small letter before the dash (`5b-4`, `8f-3`).
            + matches(of: #"(?<![A-Za-z0-9_.-])[0-9]{1,2}[a-z]-[0-9]{1,3}(?![A-Za-z0-9_])"#, in: comment)
            // A mark of the channel: `K-` and a word, with or without parts
            // (`K-W4902`, `K-TAB-100`, `K-START-HANGS`).
            + matches(of: #"(?<![A-Za-z0-9_.-])K-[A-Z0-9][A-Za-z0-9]*(?:-[A-Za-z0-9]+)*(?![A-Za-z0-9_])"#, in: comment))
            .filter { !outsideVocabulary.contains($0) }
    }

    /// Letter shorthands per file. The stock is EMPTY: every one in the app
    /// was rewritten by hand, keeping the reason it stood for, so a letter
    /// shorthand in any file fails the fence. A file named here that no
    /// longer exists would be a ghost and fail it too.
    nonisolated static let letterShorthandStock: [String: Int] = [:]

    @Test("letter shorthands in comments only fall, per file", .needsTheSources)
    func letterShorthandsOnlyFall() throws {
        let files = Self.sourceTexts()
        #expect(!files.isEmpty, "der Zaun hat keine Quelldatei gelesen, also misst er nichts")
        var perFile: [String: [String]] = [:]
        for (name, text) in files {
            for (number, comment) in Self.comments(in: text) {
                for hit in Self.letterShorthands(in: comment) { perFile[name, default: []].append("\(number + 1) \(hit)") }
            }
        }
        let drift = StockDrift.findings(counts: perFile.mapValues(\.count), stock: Self.letterShorthandStock)
        #expect(drift.isEmpty, "a shorthand says nothing to a stranger, write the reason instead; or the stock fell, write it back as measured: \(drift) \(perFile)")
        let names = Set(files.map(\.name))
        let ghosts = Self.letterShorthandStock.keys.filter { !names.contains($0) }.sorted()
        #expect(ghosts.isEmpty, "the stock names files that are gone: \(ghosts)")
    }

    /// A comment without its code spans. A test names a fixture (`B1`) or
    /// plants the very shape a fence counts (`E83`), and it does so in
    /// backticks; outside them it follows the app's rule. The limit this
    /// draws: a shorthand written in backticks passes the fence, and only
    /// review catches one that is not a fixture or a planted shape.
    static func withoutCodeSpans(_ comment: String) -> String {
        comment.replacingOccurrences(of: #"`[^`]*`"#, with: "``", options: .regularExpression)
    }

    @Test("letter shorthands in test comments: none outside backticks", .needsTheSources)
    func letterShorthandsStayOutOfTheTests() throws {
        let files = Self.sourceTexts(in: ["MaerTests", "MaerUITests"])
        #expect(files.count > 100, "der Zaun hat die Tests nicht gelesen, also misst er nichts: \(files.count)")
        var found: [String] = []
        for (name, text) in files {
            for (number, comment) in Self.comments(in: text) {
                for hit in Self.letterShorthands(in: Self.withoutCodeSpans(comment)) { found.append("\(name):\(number + 1) \(hit)") }
            }
        }
        #expect(found.isEmpty, "a shorthand says nothing to a stranger; write the reason instead: \(found)")
    }

    /// German function words that English never writes in lowercase. A
    /// quoted title or a code span is content and stays out of the count.
    /// The limit this draws: German prose put in quotes passes the fence,
    /// and so does a German line built only of words not listed here
    /// (a heading like `Musik`); review catches those.
    static let germanFunctionWords: Set<String> = [
        "und", "nicht", "weil", "fuer", "für", "wird", "sonst", "ist", "dem", "eine", "einen",
        "auf", "mit", "noch", "auch", "oder", "wenn", "bleibt", "steht", "kein", "keine",
        "ueber", "über", "sich", "der", "den", "des", "das", "nie", "ein", "zu", "von", "im",
        "wie", "dass", "sind", "kann", "muss", "bei", "nach", "aus", "ohne", "immer", "schon",
        "hier", "dort", "wir", "ich", "zum", "zur", "vom",
        // A comment of a few words can carry none of the above.
        "zurueck", "zurück", "spaet", "spät", "jetzt", "nur", "aber", "dann",
    ]

    static func germanWords(in comment: String) -> [String] {
        let prose = withoutCodeSpans(comment)
            .replacingOccurrences(of: #""[^"]*"|„[^“"]*[“"]|'[^' ]*'"#, with: " ", options: .regularExpression)
        return prose.split(whereSeparator: { !$0.isLetter }).map(String.init)
            .filter { germanFunctionWords.contains($0) }
    }

    @Test("app comments are English: no German function word outside quotes", .needsTheSources)
    func appCommentsAreEnglish() throws {
        let files = Self.sourceTexts()
        #expect(!files.isEmpty, "der Zaun hat keine Quelldatei gelesen, also misst er nichts")
        var found: [String] = []
        for (name, text) in files {
            for (number, comment) in Self.comments(in: text) {
                let words = Self.germanWords(in: comment)
                if !words.isEmpty { found.append("\(name):\(number + 1) \(words)") }
            }
        }
        #expect(found.isEmpty, "a comment in the app is English; a German title goes in quotes: \(found)")
    }

    /// The display name of each `@Test` and `@Suite`, per line: the first
    /// string literal right after the bracket.
    static func testNames(in text: String) -> [(index: Int, name: String)] {
        let pattern = #/@(?:Test|Suite)\("((?:[^"\\]|\\.)*)"/#
        var out: [(Int, String)] = []
        for (index, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            for match in String(line).matches(of: pattern) { out.append((index, String(match.output.1))) }
        }
        return out
    }

    @Test("test comments and test names are English: no German function word outside quotes", .needsTheTests)
    func testCommentsAndNamesAreEnglish() throws {
        let files = Self.sourceTexts(in: ["MaerTests", "MaerUITests"])
        try #require(files.count > 100, "the fence read no test file: \(files.count)")
        var found: [String] = []
        for (name, text) in files {
            for (number, comment) in Self.comments(in: text) {
                let words = Self.germanWords(in: comment) + Self.workPackageNumbers(in: comment)
                if !words.isEmpty { found.append("\(name):\(number + 1) \(words)") }
            }
            for (number, title) in Self.testNames(in: text) {
                let words = Self.germanWords(in: title.replacingOccurrences(of: "\\\"", with: "\""))
                if !words.isEmpty { found.append("\(name):\(number + 1) name \(words)") }
            }
        }
        #expect(found.isEmpty, "a test comment and a test name are English; a German title goes in quotes: \(found)")
    }

    @Test("the test name reader takes the first string of a test and a suite")
    func testNamesReadTheFirstString() {
        // The lines are joined at run time, so the fence never reads them as names of this file.
        let text = [
            "@" + #"Suite("eine Suite") struct S {"#,
            "@" + #"Test("the name \"mit\" a quote", .needsTheTests, arguments: ["und"])"#,
            #"#expect(x, "not a name")"#,
        ].joined(separator: "\n")
        #expect(Self.testNames(in: text).map(\.name) == ["eine Suite", #"the name \"mit\" a quote"#])
        #expect(Self.germanWords(in: "eine Suite") == ["eine"])
        #expect(Self.germanWords(in: #"the name "mit" a quote"#).isEmpty, "a quoted word inside a name is content")
    }

    private static func isWordCharacter(_ character: Character) -> Bool {
        character.isLetter || character.isNumber || character == "-" || character == "_"
    }

    /// `R45`, `P10`, `Auftrag K`, `Auflage 1`. Wikidata properties share the
    /// letter-plus-number shape and are named above as exceptions.
    static func orderShorthands(in line: String) -> [String] {
        var hits: [String] = []
        for word in line.split(whereSeparator: { !isWordCharacter($0) }) {
            let token = String(word)
            guard token.count >= 2, let first = token.first,
                  first == "R" || first == "P",
                  token.dropFirst().allSatisfy(\.isNumber)
            else { continue }
            if wikidataProperties.contains(token) { continue }
            hits.append(token)
        }
        if line.contains("Auftrag ") { hits.append("Auftrag") }
        hits += workPackageNumbers(in: line)
        hits += decisionWords(in: line)
        // A build number and a finding number (`Build 48`, `47-6`) are the
        // same history in another shape. A range of numbers (`0,99-1,49`)
        // is not: a digit or a comma beside it keeps it out. A letter in
        // front (`A27-3`) is the older form of the letter shorthands, which
        // this line does not count.
        hits += matches(of: #"Build [0-9]+"#, in: line)
        hits += matches(of: #"(?<![0-9A-Za-z,.])[0-9]{2}-[0-9](?![0-9,.])"#, in: line)
        return hits
    }

    /// The words that note who settled something instead of what the code
    /// does, in any case and form, also before a bracket or a full stop.
    nonisolated static let decisionStems = ["entscheid", "ausnahme", "auflage"]

    /// The English forms of the same note. A bare "decided" or "decision"
    /// mostly says what the code settles ("decided by its own rule"), so
    /// only the shapes of a settlement count: with its date, in brackets,
    /// the phrase of an agreement, an exception with a shorthand, a person
    /// behind "per".
    nonisolated static let decisionPatterns = [
        #"(?i)\b(decided|decision)\b[^.]{0,20}[0-9]{2}\.[0-9]{2}\."#,
        #"(?i)\b(decided|decision)\b[^.]{0,20}\b(?:[0-9]\.[0-9]{1,2}|[0-9]{2}\.[0-9])\.[0-9]{4}\b"#,
        #"(?i)\b(decided|decision)\b[^.]{0,20}\b[0-9]\.1[0-2]\."#,
        #"(?i)\b(decided|decision)\b[^.]{0,20}\b[0-9]{4}-[0-9]{2}-[0-9]{2}\b"#,
        #"(?i)\(\s*decision"#,
        #"(?i)\bas (agreed|decided)\b"#,
        #"\b[Ee]xceptions?\s+\(?[A-Z]{1,3}[0-9]+"#,
        #"(?i)\bper\s+(laurenz|momo|pie|takt|wache|fable|chonk|lechonk|kreide)\b"#,
    ]

    /// A work package's number (`Teil 2`) is history; a quoted one
    /// ("Teil 3 von 5", an episode marker the code reads) or one in
    /// backticks is content. The app's order fence and the tests' English
    /// fence ask this.
    static func workPackageNumbers(in line: String) -> [String] {
        let unquoted = withoutCodeSpans(line)
            .replacingOccurrences(of: #""[^"]*"|„[^“"]*[“"]"#, with: " ", options: .regularExpression)
        return matches(of: #"\bTeil [0-9]+"#, in: unquoted)
    }

    static func decisionWords(in line: String) -> [String] {
        let lowered = line.lowercased()
        return decisionStems.filter { lowered.contains($0) } + decisionPatterns.flatMap { matches(of: $0, in: line) }
    }

    /// Comments on neighbouring lines as one block of prose: the slashes
    /// gone, the lines joined with a space, keyed by the block's first line.
    static func commentBlocks(in text: String) -> [(index: Int, lines: [String], prose: String)] {
        var blocks: [(index: Int, lines: [String], prose: String)] = []
        var last = -2
        for (index, comment) in comments(in: text) {
            let prose = comment.replacingOccurrences(of: #"^/[/*]+!?\s*"#, with: "", options: .regularExpression)
            if index == last + 1, !blocks.isEmpty {
                blocks[blocks.count - 1].lines.append(comment)
                blocks[blocks.count - 1].prose += " " + prose
            } else {
                blocks.append((index, [comment], prose))
            }
            last = index
        }
        return blocks + blockComments(in: text)
    }

    /// A `/* … */` comment over several lines as one block: its lines between
    /// the markers carry no slashes, so the line reader does not see them.
    static func blockComments(in text: String) -> [(index: Int, lines: [String], prose: String)] {
        var blocks: [(index: Int, lines: [String], prose: String)] = []
        var open: (index: Int, lines: [String])?
        for (index, raw) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            let line = String(raw)
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if var current = open {
                current.lines.append(line)
                open = current
                if trimmed.contains("*/") {
                    let prose = current.lines
                        .map { $0.replacingOccurrences(of: #"^\s*(/\*+|\*+/?)?\s*|\s*\*/.*$"#, with: "", options: .regularExpression) }
                        .joined(separator: " ")
                    blocks.append((current.index, current.lines, prose))
                    open = nil
                }
            } else if trimmed.hasPrefix("/*"), !trimmed.contains("*/") {
                open = (index, [line])
            }
        }
        return blocks
    }

    /// The settlement notes a block carries across a line break: the hits
    /// of the English forms in the joined prose that no single line of the
    /// block holds. A note on one line is the line fence's.
    static func decisionNotesAcrossLines(in text: String) -> [(index: Int, hit: String)] {
        commentBlocks(in: text).flatMap { block in
            decisionPatterns.flatMap { matches(of: $0, in: block.prose) }
                .filter { hit in !block.lines.contains { $0.contains(hit) } }
                .map { (block.index, $0) }
        }
    }

    /// The comment lines of the test targets that carry such a word, per
    /// file, measured when the fence widened to them. A file may only fall,
    /// and a fall lowers its number here.
    /// STOCK WITHOUT SINGLE REASONS: one sentence covers every entry, each is
    /// the count that stood on the day of measuring, none chosen on its own.
    nonisolated static let testDecisionStock: [String: Int] = [
        "MediaDownloadOfferTests.swift": 1,
        "ProjectFileIntegrityTests.swift": 1,
        "PublicReadmeFenceTests.swift": 2,
        "StockReasonFenceTests.swift": 1,
    ]

    @Test("decision words in the comments of the tests only fall", .needsTheTests)
    func testCommentsLoseDecisionWords() throws {
        let files = Self.sourceTexts(in: ["MaerTests", "MaerUITests"])
        try #require(files.count > 100, "the fence read no test file")
        var measured: [String: Int] = [:]
        for (name, text) in files {
            let count = Self.comments(in: text).filter { !Self.decisionWords(in: $0.comment).isEmpty }.count
                + Self.decisionNotesAcrossLines(in: text).count
            if count > 0 { measured[name, default: 0] += count }
        }
        let drift = StockDrift.findings(counts: measured, stock: Self.testDecisionStock)
        #expect(drift.isEmpty, "a test comment notes a decision, or a test file carries fewer and its stock is not lowered: \(drift)")
    }

    /// The first string of a test's name or of a message, per line: right
    /// after the bracket of `@Test(`, `@Suite(`, `#expect(`, `#require(` and
    /// `Issue.record(`, or after the first comma when the part before holds
    /// no string. A message behind a condition that holds a string itself
    /// is not read.
    nonisolated static let labelPattern =
        #"(?:@Test|@Suite|#expect|#require|Issue\.record)\((?:[^"\n]*?,\s*)?"((?:[^"\\]|\\.)*)""#

    /// A shorthand before a colon at the start: a commit (`e4bd910:`), a
    /// mark with a number (`TF-9:`, `S3:`, `F5b-4b:`), a word with a number
    /// or a letter (`Teil 2:`, `Weg B:`), or a short capital word.
    nonisolated static let shorthandPattern =
        #"^(?:[A-Za-z]{1,4}-?[0-9][0-9A-Za-z]*(?:-[0-9A-Za-z]+)*|[A-Z]{1,4}(?:-[0-9A-Za-z]+)+|[0-9a-f]{7,}|[A-Z][a-z]+ [0-9A-Z][0-9a-z]{0,2}|[A-Z]{2,4})(?: [A-Z0-9][0-9A-Za-z]{0,2})*:(?=\s|$)"#

    /// The words that name only the history of a change, and the form of a
    /// mark of the channel.
    nonisolated static let historyPattern = #"(?i:auflage|abnahme|nachbesserung)|(?<![A-Za-z])K-[A-Z0-9]"#

    /// Short capital words in front that name the thing, each with why. This
    /// list grows by hand only.
    nonisolated static let shorthandsOfTheThing: [String: String] = [
        "ABS": "the service the names are read from",
        "CH": "the country whose city names are merged",
        "SRT": "the transcript format the cues are read in",
        "VTT": "the transcript format the cues are read in",
    ]

    /// What a name or a message notes of the history instead of the thing.
    static func historyMarks(in label: String) -> [String] {
        var marks = matches(of: Self.shorthandPattern, in: label).filter {
            Self.shorthandsOfTheThing[String($0.dropLast())] == nil
        }
        marks += matches(of: Self.historyPattern, in: label)
        return marks
    }

    /// The names and messages of a file with their one-based line.
    static func labels(in text: String) -> [(line: Int, label: String)] {
        guard let regex = try? NSRegularExpression(pattern: Self.labelPattern) else {
            Issue.record("the label pattern does not compile")
            return []
        }
        var out: [(Int, String)] = []
        for (index, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            let line = String(line)
            for match in regex.matches(in: line, range: NSRange(line.startIndex..., in: line)) {
                if let range = Range(match.range(at: 1), in: line) { out.append((index + 1, String(line[range]))) }
            }
        }
        return out
    }

    @Test("Names and messages of the checks name the thing: no shorthand up front, no history", .needsTheTests)
    func testLabelsNameTheThing() throws {
        let files = Self.sourceTexts(in: ["MaerTests", "MaerUITests"])
        try #require(files.count > 100, "the fence read no test file")
        var found: [String] = []
        for (name, text) in files {
            for (line, label) in Self.labels(in: text) where !Self.historyMarks(in: label).isEmpty {
                found.append("\(name):\(line) \(label.prefix(60))")
            }
        }
        #expect(found.isEmpty, "a name or a message notes the history, not the thing: \(found)")
    }

    @Test("the reader of the names catches both forms and leaves the thing alone")
    func historyMarksReadBothForms() {
        let noted = ["W-1: x", "e4bd910: x", "Teil 2: x", "S2b I1: x", "kurz, Abnahme folgt", "nach K-W4902", "TF-9 Z2: x"]
        for label in noted { #expect(!Self.historyMarks(in: label).isEmpty, "\(label)") }
        let thing = ["CH: variants merge", "SRT: cues", "Stand 59:00 von 60:00", "Mär Sync: x", "die Regel: x", "Musik: x"]
        for label in thing { #expect(Self.historyMarks(in: label).isEmpty, "\(label)") }
        let text = "    @Test(\"S3: a\")\n    #expect(x, \"I1: b\")\n    #expect(y == \"z\", \"c\")"
        #expect(Self.labels(in: text).map(\.label) == ["S3: a", "I1: b"])
    }

    /// A step of a plan (`3b`, `4b`): the older comments still carry some,
    /// so this form has a stock that may only fall.
    static func planSteps(in line: String) -> [String] {
        // A hyphen in front is a name (`FNV-1a`), not a step.
        matches(of: #"(?<![0-9A-Za-z_-])[0-9]{1,2}[a-f](?![0-9A-Za-z_])"#, in: line)
    }

    /// The comment lines naming a plan step. The stock is EMPTY: every one
    /// was rewritten by hand, so a new plan step in a comment fails the fence.
    nonisolated static let planStepStock = 0

    @Test("plan steps in comments only fall", .needsTheSources)
    func planStepsOnlyFall() throws {
        let files = Self.sourceTexts()
        #expect(!files.isEmpty, "der Zaun hat keine Quelldatei gelesen, also misst er nichts")
        var found: [String] = []
        for (name, text) in files {
            for (number, comment) in Self.comments(in: text) {
                for hit in Self.planSteps(in: comment) { found.append("\(name):\(number + 1) \(hit)") }
            }
        }
        let drift = StockDrift.total(found.count, stock: Self.planStepStock)
        #expect(drift == nil, "a plan step names history, not the code (\(drift ?? "")): \(found)")
    }

    /// The history shorthands of the older passes, which the order
    /// shorthands above do not know: a numbered pass (`X²·3`, `Welle 2`,
    /// `Teil 3`), a way of a plan (`Weg B`), a test round (`GT 3.2`, `GT-8`)
    /// and a decision mark (`(decided)`). Each tells a stranger nothing.
    static func historyShorthands(in line: String) -> [String] {
        var hits: [String] = []
        for pattern in [#"X²·[0-9]*"#, #"\bWelle [0-9]+"#, #"\bTeil [0-9]+"#,
                        #"\bWeg [A-Z](?![A-Za-zÄÖÜäöü])"#, #"\bGT[- ]?[0-9]+(?:\.[0-9]+)?"#, #"\(decided\)"#] {
            hits += matches(of: pattern, in: line)
        }
        return hits
    }

    /// The comment lines in the sources that carry such a shorthand, per
    /// file, measured 11.10.2026 when the fence learned the forms: 80 lines
    /// in 36 files. The stock is the count; a line rewritten lowers it.
    /// STOCK WITHOUT SINGLE REASONS: one sentence covers every entry, each is
    /// the count that stood on the day of measuring, none chosen on its own.
    nonisolated static let historyShorthandStock: [String: Int] = ["PodcastWorkOrder.swift": 3, "MusicLibraryPages.swift": 2, "PlayerView.swift": 2, "PodcastNavigation.swift": 2, "MusicNavigation.swift": 1, "MusicView.swift": 1, "PodcastSections.swift": 1, "PodcastsView.swift": 1]

    @Test("History shorthands of older runs in comments are counted per file, the count is the stock", .needsTheSources)
    func historyShorthandsAreCounted() throws {
        let files = Self.sourceTexts()
        #expect(!files.isEmpty, "der Zaun hat keine Quelldatei gelesen, also misst er nichts")
        var counts: [String: Int] = [:]
        for (name, text) in files {
            let lines = Self.comments(in: text).filter { !Self.historyShorthands(in: $0.comment).isEmpty }.count
            if lines > 0 { counts[name, default: 0] += lines }
        }
        let drift = StockDrift.findings(counts: counts, stock: Self.historyShorthandStock)
        #expect(drift.isEmpty, "a history shorthand says nothing to a stranger, or a stock above the count: \(drift)")
        // The reader, both ways.
        #expect(Self.historyShorthands(in: "/// X²·1: the CC capsule") == ["X²·1"])
        #expect(Self.historyShorthands(in: "// Teil 3: play frequency") == ["Teil 3"])
        #expect(Self.historyShorthands(in: "// since Welle 2 the row") == ["Welle 2"])
        #expect(Self.historyShorthands(in: "// Weg B keeps it") == ["Weg B"])
        #expect(Self.historyShorthands(in: "// measured in GT 3.2 and GT-8") == ["GT 3.2", "GT-8"])
        #expect(Self.historyShorthands(in: "// the slider (decided) stays") == ["(decided)"])
        #expect(Self.historyShorthands(in: "// a part of the way back, Wegweiser, Teilnehmer").isEmpty)
    }

    private static func matches(of pattern: String, in line: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            Issue.record("the pattern does not compile: \(pattern)")
            return []
        }
        let range = NSRange(line.startIndex..., in: line)
        return regex.matches(in: line, range: range).compactMap { Range($0.range, in: line).map { String(line[$0]) } }
    }

    /// The instrument itself, in both directions: a planted line goes red, the
    /// copyright line and the external vocabulary stay green.
    @Test("the two fences fire on a planted line and stay quiet on the header")
    func theFencesFireInBothDirections() {
        let names = PublicReadmeFenceTests.roleNameHits
        #expect(!names("/// Laurenz am Geraet: kein Bild", nil).isEmpty)
        #expect(names("// Copyright (C) 2026 Laurenz Schröder", nil).isEmpty)
        #expect(names("/// one Piece of the answer", nil).isEmpty)
        #expect(names("/// see fable-auftraege", nil).contains("fable-auftraege"),
                "a channel branch carries the name, and the history no longer does")
        #expect(names("/// the account momo-bot and pie-berichte", nil) == ["momo-bot", "pie-berichte"])
        #expect(names("// Copyright (C) 2026 Laurenz Schröder, gemessen von Momo", nil) == ["Momo"])
        // The planted line that stood green here while the README fence
        // already knew all three forms.
        #expect(Set(names("// Pies Messung und MOMO und Takts Fund", nil)) == ["Pies", "MOMO", "Takts"])
        #expect(Self.orderShorthands(in: "/// R58: die Faecher fragen") == ["R58"])
        #expect(Self.orderShorthands(in: "/// Auftrag K settled it") == ["Auftrag"])
        #expect(Self.orderShorthands(in: "/// genre lists as one (ENTSCHEID 23.09.): a") == ["entscheid"])
        #expect(Self.orderShorthands(in: "/// what the Entscheids say") == ["entscheid"])
        #expect(Self.orderShorthands(in: "/// precision first (X2 Auflage).") == ["auflage"])
        #expect(Self.orderShorthands(in: "/// a named Ausnahme for the header") == ["ausnahme"])
        #expect(Self.orderShorthands(in: "/// the column (decided 23.10.2026), and the scopes") == ["decided 23.10."])
        #expect(Self.orderShorthands(in: "/// follow the account (decision of 03.10.2026, a new start)") == ["decision of 03.10.", "(decision"])
        #expect(Self.orderShorthands(in: "/// Mix form as decided for the rows") == ["as decided"])
        #expect(Self.orderShorthands(in: "/// kept as an exception X12 for now") == ["exception X12"])
        #expect(Self.orderShorthands(in: "/// stays, per Momo") == ["per Momo"])
        #expect(Self.orderShorthands(in: "/// stays, per LeChonk and per Kreide") == ["per LeChonk", "per Kreide"],
                "every role behind per")
        #expect(Self.orderShorthands(in: "/// the decision, see 3.5. for the rows").isEmpty,
                "a section number is no date")
        #expect(Self.orderShorthands(in: "/// stays (decided 06.09.)") == ["decided 06.09."])
        #expect(Self.orderShorthands(in: "/// stays (decided 6.9.)").isEmpty,
                "the limit, on purpose: a date counts with two-digit day and month, so a section number like 3.5. is no date and a date written 6.9. passes too")
        #expect(Self.workPackageNumbers(in: "// MARK: - Teil 2: grid sort") == ["Teil 2"], "the tests' fence asks the same helper")
        #expect(Self.workPackageNumbers(in: "/// named \"Teil 1 von 2\" and `Teil 3`").isEmpty)
        #expect(Self.orderShorthands(in: "/// kept, decided 2026-11-14 for now") == ["decided 2026-11-14"],
                "the date in its ISO form")
        #expect(Self.orderShorthands(in: "/// Teil 2: the cover of the song") == ["Teil 2"], "a work package's number")
        #expect(Self.orderShorthands(in: "/// markers like \"Teil 3 von 5\" and `Teil 3`").isEmpty,
                "a quoted marker is content")
        #expect(Self.decisionNotesAcrossLines(in: "/*\n the column (decided\n 23.10.2026) and more\n */").map(\.hit)
                == ["decided 23.10."], "a note across the lines of a block comment")
        #expect(Self.decisionNotesAcrossLines(in: "// the column\n// (decided\n// 23.10.2026) and the scopes").map(\.hit)
                == ["decided 23.10."], "a note split by a line break is one note")
        #expect(Self.decisionNotesAcrossLines(in: "// the column\n// (decided\n// 23.10.2026) and the scopes").map(\.index) == [0])
        #expect(Self.decisionNotesAcrossLines(in: "/// the column (decided 23.10.2026)\n/// and the scopes").isEmpty,
                "a note on one line is the line fence's, not counted twice")
        #expect(Self.decisionNotesAcrossLines(in: "// the column, decided\nlet x = 1\n// 23.10.2026 is a date").isEmpty,
                "code between two comments ends the block")
        #expect(Self.orderShorthands(in: "/// the heartbeat of the claim, decided by its own rule").isEmpty,
                "a decision the code makes is not a note of who settled something")
        #expect(Self.orderShorthands(in: "/// the decision follows the number, 3 per second").isEmpty)
        #expect(Self.orderShorthands(in: "/// Wikidata P154 first").isEmpty)
        #expect(Self.orderShorthands(in: "/// the row shows twelve tiles").isEmpty)
        #expect(Self.orderShorthands(in: "/// the refused feed (47-6: typed by hand)") == ["47-6"])
        #expect(Self.orderShorthands(in: "/// `maerSync` (Build 48): the address") == ["Build 48"])
        #expect(Self.orderShorthands(in: "/// answers in 0,99-1,49 s, a year 1999-2001").isEmpty)
        #expect(Self.planSteps(in: "/// Welle 3b: the full grid") == ["3b"])
        #expect(Self.planSteps(in: "/// waits 30s, a 64k buffer, an FNV-1a hash").isEmpty,
                "units and names are not steps")
        #expect(Self.orderShorthands(in: "/// mechanics never note (A27-3)").isEmpty,
                "the older letter form is not this line's count")
        // A multi-line string is content: its lines are no comments, a comment
        // behind the closing delimiter and after the literal is one.
        let multiline = "let s = \"\"\"\n    // E83 is string content\n    \"\"\" // T46 behind the close\n// X21 after the string"
        #expect(Self.comments(in: multiline).map(\.index) == [2, 3])
        #expect(Self.comments(in: multiline).flatMap { Self.letterShorthands(in: $0.comment) } == ["T46", "X21"])
        // The comment part: behind code it counts, inside a string it is none.
        let behindCode = Self.commentPart(of: "    RecentSearches.record(query)   // Y30: dedupe") ?? ""
        #expect(Self.letterShorthands(in: behindCode) == ["Y30"], "a shorthand behind code counts")
        #expect(Self.commentPart(of: #"let u = "http://host/E83" // plain"#) == "// plain")
        #expect(Self.commentPart(of: #"let s = "a // E83 inside a string""#) == nil)
        #expect(Self.commentPart(of: #"let q = "\"" // R1 after an escaped quote"#) == "// R1 after an escaped quote")
        // A raw string: a lone quote and `//` inside are text, it ends at its hashes.
        #expect(Self.commentPart(of: ##"let d = Data(#"["https://a.example/E83","x"]"#.utf8)"##) == nil)
        #expect(Self.commentPart(of: ##"let p = #"a\"// E83"# // T46 after"##) == "// T46 after")
        #expect(Self.commentPart(of: ###"let q = ##"x"# // E83 still inside"## // R1"###) == "// R1")
        #expect(Self.letterShorthands(in: Self.commentPart(of: "cancel { _ in /* T46 */ }") ?? "") == ["T46"])
        #expect(Self.letterShorthands(in: "/// TF-9, GT-11, F5b-4, A27-3, E83") == ["TF-9", "GT-11", "F5b-4", "A27-3", "E83"])
        #expect(Self.letterShorthands(in: "/// draws only what changed (K-TAB-100), see K-START-HANGS and K-W4902")
                    == ["K-TAB-100", "K-START-HANGS", "K-W4902"], "a mark of the channel slips through")
        #expect(Self.letterShorthands(in: "// the hybrid of X25519 and ML-KEM-768, OK-ish").isEmpty,
                "a name with a K inside is no mark of the channel")
        #expect(Self.letterShorthands(in: "// SPDX GPL-3, UTF-8, SWR3, AX3, FNV-1a, `audio/*`").isEmpty,
                "outside vocabulary is named, not matched around")
        #expect(Self.letterShorthands(in: Self.withoutCodeSpans("// `B1` has no stamp, T46 does")) == ["T46"],
                "a code span is exempt, the prose beside it is not")
        #expect(Self.letterShorthands(in: Self.withoutCodeSpans("// a lone ` T46 is prose")) == ["T46"])
        #expect(Self.letterShorthands(in: "/// #51/W1 and Teil 3/Y4a") == ["W1", "Y4a"], "a slash hides nothing")
        #expect(Self.letterShorthands(in: "/// it stays (46-1), (128-44) is a catalog code, 30-41 s a range") == ["46-1"],
                "a decision's number in parentheses counts, a catalog code and a range do not")
        #expect(Self.germanWords(in: "// bearable, because a missing file is no error").isEmpty)
        #expect(Self.germanWords(in: "// tragbar, weil eine fehlende Datei kein Fehler ist") == ["weil", "eine", "kein", "ist"])
        #expect(Self.germanWords(in: "// the row („Krieg und Frieden\") and \"Wir sind der Westen\"").isEmpty,
                "a quoted title is content")
        #expect(Self.germanWords(in: "// „Krieg und Frieden\" bleibt stehen") == ["bleibt"],
                "prose beside the quote in the same line still counts")
        #expect(Self.proseDashes(in: "/// one thought — and a second one"))
        #expect(!Self.proseDashes(in: "/// the deck shows \"Artist — Title\""))
        #expect(!Self.proseDashes(in: "/// one thought. And a second one"))
    }

    /// One thought, one sentence. Where a dash used to hold two statements
    /// together, there are two sentences now. A dash inside a quoted value
    /// stays: there it is the content the code handles, not prose.
    static func proseDashes(in line: String) -> Bool {
        var insideDouble = false
        var insideBacktick = false
        for character in line {
            if character == "\"" { insideDouble.toggle() }
            if character == "`" { insideBacktick.toggle() }
            if character == "\u{2014}", !insideDouble, !insideBacktick { return true }
        }
        return false
    }

    @Test("no comment holds two statements together with a dash", .needsTheSources)
    func commentsCarryNoProseDashes() throws {
        let files = Self.sourceTexts()
        #expect(!files.isEmpty, "der Zaun hat keine Quelldatei gelesen, also misst er nichts")
        var offenders: [String] = []
        for (name, text) in files {
            let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
            for (number, line) in lines.enumerated() where number >= 5 {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                guard trimmed.hasPrefix("//"), Self.proseDashes(in: String(line)) else { continue }
                offenders.append("\(name):\(number + 1)")
            }
        }
        #expect(offenders.isEmpty, "a dash still carries two statements: \(offenders)")
    }

    /// The ID move is OVER: with the end of the bridge era the three
    /// pinned places (KVS pot, app group,
    /// CloudKit container) and the old keychain service dropped as well. The old
    /// stem may appear NOWHERE in Sources any more, not even the old
    /// project name as a code or path name. The only exception is the
    /// retirement reference of the keychain hygiene, which must name the old service
    /// for DELETING.
    /// The Mac emergency measure holds only as long as it is the ONLY slider place:
    /// a second bare `Slider(` anywhere bypasses it silently,
    /// and the crash would be back without anyone noticing.
    /// A pure domain type must not live in a file that imports a
    /// framework: the address alone made PodcastShow
    /// and PodcastEpisode unreachable for the pure layer (the
    /// source guard translates our real decoder on Linux,
    /// Foundation-only, and rejected the file). The type is innocent,
    /// the address was not.
    @Test("Codable domain types do not live in framework files", .needsTheSources)
    func codableTypesLiveInPureFiles() throws {
        // The INVENTORY (enumeration duty of the decision): these
        // four still live in framework files today. They are no
        // free pass, but the list that is worked off as soon as
        // one of them really blocks the pure layer; the
        // podcast types moved out because they DID.
        let bestand: Set<String> = ["LibraryDiskCache", "ListeningStatsData",
                                    "LyricsLine", "SongLyrics"]
        var offenders: [String] = []
        for file in Self.sourceFiles() {
            let text = try SourceTree.text(file)
            let frameworks = ["import Combine", "import SwiftUI", "import UIKit"]
            guard frameworks.contains(where: { text.contains($0) }) else { continue }
            for (number, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
                // ONLY standalone types: a NESTED (indented)
                // type belongs to its owner and rightly shares its address.
                // The question is the home of the domain type,
                // not that of an inner report record.
                guard !line.hasPrefix(" "), !line.hasPrefix("\t") else { continue }
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                guard trimmed.hasPrefix("nonisolated struct ") || trimmed.hasPrefix("struct ") else { continue }
                guard trimmed.contains(": Codable") || trimmed.contains(", Codable") else { continue }
                let name = trimmed.replacingOccurrences(of: "nonisolated ", with: "")
                    .dropFirst("struct ".count)
                    .prefix { $0.isLetter || $0.isNumber }
                if !bestand.contains(String(name)) {
                    offenders.append("\(file.lastPathComponent):\(number + 1) \(name)")
                }
            }
        }
        #expect(offenders.isEmpty,
                "ein Codable-Domaenentyp in einer Framework-Datei: \(offenders)")
        // Red probe: the fence would see exactly this form.
        #expect("nonisolated struct X: Codable, Sendable {".contains(": Codable"))
    }

    /// The files that the source check translates on Linux are in
    /// ONE list, `tools/source-check/quellen.json`; the check reads
    /// the same file at the pinned state. Only these files must get by with
    /// what Linux has: before, the rule applied to all of
    /// `Sources/Models`, and the list lay in another repo and ran away
    /// from the app. Positive list instead of memory, the count by name
    /// by RELATIVE path. The checker as a pure function over ONE line,
    /// so that the red probe feeds the CHECKER and not a string.
    struct PureSources: Decodable {
        let sources: [String]
        let allowedImports: Set<String>
        let holdings: [String: Set<String>]

        enum CodingKeys: String, CodingKey {
            case sources = "quellen", allowedImports = "erlaubte_importe", holdings = "bestand"
        }

        init(sources: [String], allowedImports: Set<String>, holdings: [String: Set<String>]) {
            self.sources = sources
            self.allowedImports = allowedImports
            self.holdings = holdings
        }
    }

    static func pureSources() throws -> PureSources {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: root.appendingPathComponent("tools/source-check/quellen.json"))
        return try JSONDecoder().decode(PureSources.self, from: data)
    }

    /// The module an import line brings in when the list does not allow it
    /// for this file; attributes (`@preconcurrency`) and a declaration kind
    /// (`import struct Foundation.URL`) do not hide the module.
    nonisolated static func offendingImport(line: String, relativePath: String, list: PureSources) -> String? {
        let kinds: Set<String> = ["struct", "class", "enum", "protocol", "typealias", "func", "var", "let"]
        var words = line.split(separator: " ").map(String.init).drop { $0.hasPrefix("@") }
        guard words.first == "import" else { return nil }
        words = words.dropFirst().drop { kinds.contains($0) }
        guard let word = words.first else { return nil }
        let module = String(word.prefix { $0.isLetter || $0.isNumber || $0 == "_" })
        if list.allowedImports.contains(module) { return nil }
        if list.holdings[relativePath]?.contains(module) == true { return nil }
        return module
    }

    @Test("the files of the source check import only what Linux has", .needsTheSources)
    func pureSourcesImportOnlyWhatLinuxHas() throws {
        let list = try Self.pureSources()
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        var missing: [String] = []
        var offenders: [String] = []
        for relative in list.sources {
            guard let text = try? String(contentsOf: root.appendingPathComponent(relative), encoding: .utf8) else {
                missing.append(relative); continue
            }
            for (number, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if let module = Self.offendingImport(line: trimmed, relativePath: relative, list: list) {
                    offenders.append("\(relative):\(number + 1) \(module)")
                }
            }
        }
        #expect(!list.sources.isEmpty, "the list reads empty")
        #expect(list.sources.count == Set(list.sources).count, "a file stands twice in the list")
        #expect(missing.isEmpty, "listed but not in the tree, the list is behind the app: \(missing)")
        #expect(offenders.isEmpty, "a module Linux does not have in a file of the source check: \(offenders)")
        #expect(Set(list.holdings.keys).isSubset(of: Set(list.sources)), "a holding for a file the list does not carry")
        // Red probes on the CHECKER, in both directions.
        let probe = PureSources(sources: ["Sources/A.swift"], allowedImports: ["Foundation"],
                                holdings: ["Sources/A.swift": ["SQLite3"]])
        #expect(Self.offendingImport(line: "import SwiftUI", relativePath: "Sources/A.swift", list: probe) == "SwiftUI")
        #expect(Self.offendingImport(line: "@preconcurrency import Combine", relativePath: "Sources/A.swift", list: probe) == "Combine")
        #expect(Self.offendingImport(line: "import struct UIKit.UIImage", relativePath: "Sources/A.swift", list: probe) == "UIKit")
        #expect(Self.offendingImport(line: "import SQLite3", relativePath: "Sources/A.swift", list: probe) == nil)
        #expect(Self.offendingImport(line: "import SQLite3", relativePath: "Sources/Sub/A.swift", list: probe) == "SQLite3")
        #expect(Self.offendingImport(line: "import Foundation", relativePath: "Sources/B.swift", list: probe) == nil)
        #expect(Self.offendingImport(line: "let x = 1 // import SwiftUI", relativePath: "Sources/B.swift", list: probe) == nil)
    }

    /// Image bytes leave through ONE door that raises cleartext addresses
    /// to https; a call site that reads from the session directly would
    /// be refused by App Transport Security on every feed with `http://`
    /// images and show a placeholder instead.
    @Test("Image bytes come only through the one door that lifts http to https", .needsTheSources)
    func coverBytesPassTheOneDoor() throws {
        var offenders: [String] = []
        for file in Self.sourceFiles() where file.lastPathComponent != "URLSession+Maer.swift" {
            let text = try SourceTree.text(file)
            for (number, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
                let squeezed = line.split(separator: " ").joined()
                if squeezed.contains("coverImage.data(from:") {
                    offenders.append("\(file.lastPathComponent):\(number + 1)")
                }
            }
        }
        #expect(offenders.isEmpty, "these read image bytes past the https door: \(offenders)")
        // Red probe: the fence would see exactly this line, also with whitespace.
        #expect("try await URLSession.coverImage .data(from: url)".split(separator: " ").joined().contains("coverImage.data(from:"))
        #expect(!"try await URLSession.coverImage.coverData(from: url)".contains("coverImage.data(from:"))
    }

    /// The archive.org identifier is cut out of an item id in ONE place,
    /// which knows the song address. A surface that drops the prefix itself
    /// sends `%23<index>` into every link for a song.
    @Test("the archive.org identifier is cut from the id in only one place", .needsTheSources)
    func archiveIdentifierIsCutInOnePlace() throws {
        var offenders: [String] = []
        for file in Self.sourceFiles() where file.lastPathComponent != "FreeCatalog.swift" {
            let text = try SourceTree.text(file)
            for (number, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
                let squeezed = line.split(separator: " ").joined()
                if squeezed.contains("dropFirst(FreeCatalog.archivePrefix.count)") {
                    offenders.append("\(file.lastPathComponent):\(number + 1)")
                }
            }
        }
        #expect(offenders.isEmpty, "these cut the archive identifier themselves: \(offenders)")
        #expect("String(id.dropFirst(FreeCatalog.archivePrefix.count))".contains("dropFirst(FreeCatalog.archivePrefix.count)"))
    }

    @Test("no system slider in Sources, the bar is the PlatformScrubber", .needsTheSources)
    func sliderLivesOnlyInThePlatformScrubber() throws {
        var offenders: [String] = []
        for file in Self.sourceFiles() {
            let text = try SourceTree.text(file)
            for (number, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                guard !trimmed.hasPrefix("//"), !trimmed.hasPrefix("///") else { continue }
                if trimmed.contains("Slider(") {
                    offenders.append("\(file.lastPathComponent):\(number + 1)")
                }
            }
        }
        #expect(offenders.isEmpty,
                "ein System-Slider statt des einen Balkens: \(offenders)")
        // Red probe: the fence would see exactly this line.
        #expect("        Slider(value: $x, in: 0...1)".contains("Slider("))
    }

    /// The gear belongs to the tab roots and to no pushed page.
    /// The rule was justified before, but invisible from outside: the
    /// user cannot tell by looking at a surface whether it is a root or pushed,
    /// and read the difference as arbitrariness. A fence instead of a
    /// comment, because the next detail page would otherwise bring it
    /// back. The tab root carries it in two places, never both
    /// at once: in the header row, and with a side bar at the top of the
    /// column, only at the root, because the header row there ends at the
    /// status bar and a pushed page carries the system's
    /// back button at this spot.
    nonisolated static let gearExceptions: [String: String] = [
        "SettingsView.swift": "das Zeichen des Bereichs Allgemein in der Bereichsleiste der Einstellungen, kein Weg in sie",
    ]

    @Test("the gear appears only at the tab root, in header row and side column", .needsTheSources)
    func settingsGearLivesOnlyAtTheTabRoot() throws {
        var fundstellen: [String] = []
        var ausnahmen: Set<String> = []
        for file in Self.sourceFiles() {
            let text = try SourceTree.text(file)
            for number in Self.gearLines(in: text) {
                if Self.gearExceptions[file.lastPathComponent] != nil {
                    ausnahmen.insert(file.lastPathComponent)
                } else {
                    fundstellen.append("\(file.lastPathComponent):\(number)")
                }
            }
        }
        #expect(fundstellen.count == 2,
                "das Zahnrad steht nicht mehr an genau zwei Stellen der Tab-Wurzel: \(fundstellen)")
        #expect(fundstellen.allSatisfy { $0.hasPrefix("LibraryView.swift") },
                "eine Stelle ist nicht die Tab-Wurzel: \(fundstellen)")
        #expect(ausnahmen == Set(Self.gearExceptions.keys),
                "eine Ausnahme ohne Zahnrad ist eine, die niemand mehr nachsieht: \(ausnahmen)")
        // The column draws it only as long as the rule shows it.
        let library = try String(
            contentsOf: SourceTree.root.appendingPathComponent("Sources/Views/LibraryView.swift"), encoding: .utf8)
        #expect(library.contains("if sideCogShown {\n                            SideRoundButton(systemImage: \"gearshape\", label: \"Settings\") { showSettings = true }"),
                "das Zahnrad der Spalte steht ohne die Regel der Tab-Wurzel")
        // Red probe of the counter: a text with two gears and one in a
        // comment counts two.
        let probe = "Image(systemName: \"gearshape\")\n// gearshape\n    systemImage: \"gearshape\","
        #expect(Self.gearLines(in: probe) == [1, 3])
    }

    /// The lines of a text (from 1) that name the gear outside a
    /// comment.
    nonisolated static func gearLines(in text: String) -> [Int] {
        text.split(separator: "\n", omittingEmptySubsequences: false).enumerated().compactMap { number, line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.hasPrefix("//"), trimmed.contains("gearshape") else { return nil }
            return number + 1
        }
    }

    @Test("the old stem no longer occurs in Sources", .needsTheSources)
    func oldIdentityStemIsGone() throws {
        let stems = ["de.lzs", "com.example.absplayer", "ABSPlayer"]
        var offenders: [String] = []
        for file in Self.sourceFiles() {
            let text = try SourceTree.text(file)
            if stems.contains(where: { text.contains($0) }) { offenders.append(file.lastPathComponent) }
        }
        #expect(offenders.isEmpty,
                "alter Identitaets-Stamm in Sources: \(offenders.sorted())")
        // Red probe: the fence would see every relapse.
        #expect("let x = \"de.lzs.\" + \"anything\"".contains("de.lzs"))
    }

    /// The old stems, as they may still appear in the documents and the
    /// tools: only the App-ID history in `docs/appstore.md` (the id itself,
    /// `de.lzs.ABSPlayer`) and a line that names this fence (the flip's
    /// own inventory row). Everything else is a line that points at a name
    /// the repository no longer has.
    nonisolated static let oldStems = ["de.lzs", "com.example.absplayer", "ABSPlayer"]

    /// Lines of one file that carry an old stem outside the two named
    /// exceptions, one-based.
    nonisolated static func oldStemLines(in text: String, fileName: String) -> [Int] {
        var out: [Int] = []
        for (index, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            guard oldStems.contains(where: line.contains) else { continue }
            if line.contains("oldIdentityStemIsGone") { continue }
            if fileName == "appstore.md" {
                // The App-ID history: every stem on the line is the id.
                let stripped = line.replacingOccurrences(of: "de.lzs.ABSPlayer", with: "")
                if !oldStems.contains(where: stripped.contains) { continue }
            }
            out.append(index + 1)
        }
        return out
    }

    @Test("the old stem no longer occurs in docs and tools", .needsTheSources)
    func oldIdentityStemIsGoneFromDocsAndTools() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        var files = try FileManager.default.contentsOfDirectory(at: root.appendingPathComponent("docs"),
                                                                includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "md" }
        files += SourceTree.files(under: root.appendingPathComponent("tools"))
        // The precondition names what the finder must see, not a count: a
        // count was a value without a reason, and it held on a working
        // tree with an untracked file while a clean checkout has exactly
        // the tracked ones (20 at the time, measured by the reviewer).
        let names = Set(files.map(\.lastPathComponent))
        for expected in ["components.md", "appstore.md", "app-keys.md", "messung.sh"] {
            try #require(names.contains(expected), "the finder must still see \(expected): \(names.sorted())")
        }
        var offenders: [String] = []
        for file in files {
            // A file that is not text (an image, a font) carries no prose.
            guard let text = try? SourceTree.text(file) else { continue }
            let lines = Self.oldStemLines(in: text, fileName: file.lastPathComponent)
            if !lines.isEmpty { offenders.append("\(file.lastPathComponent): \(lines)") }
        }
        #expect(offenders.isEmpty, "alter Identitaets-Stamm in docs oder tools: \(offenders.sorted())")
        // Red probes on the checker: a planted name is found with its line,
        // the two exceptions stay quiet, an id beside a planted name does not.
        #expect(Self.oldStemLines(in: "fine\nsee `ABSPlayerApp.init()`\n", fileName: "components.md") == [2])
        #expect(Self.oldStemLines(in: "the fence `oldIdentityStemIsGone` (de.lzs, ABSPlayer)", fileName: "components.md").isEmpty)
        #expect(Self.oldStemLines(in: "id `de.lzs.ABSPlayer` and `group.de.lzs.ABSPlayer`", fileName: "appstore.md").isEmpty)
        #expect(Self.oldStemLines(in: "id `de.lzs.ABSPlayer`, file `ABSPlayer.entitlements`", fileName: "appstore.md") == [1])
        #expect(Self.oldStemLines(in: "id `de.lzs.ABSPlayer`", fileName: "app-keys.md") == [1], "the id history is appstore.md's alone")
    }

    /// No witness returns silently, and the count only falls.
    ///
    /// The form `guard <condition> else { return }` at the start of a case is
    /// **no skipping**: the case reports PASSED and has measured
    /// nothing. It stood in fifteen places, most of them in
    /// FENCES, two with the sentence „sources unreadable, no verdict" beside it
    /// and a green checkmark below. It spread by copying,
    /// so no single fix gets rid of it.
    ///
    /// What takes its place separates the two reasons: **if the source
    /// is not included in this copy**, a condition decides that BEFORE the run
    /// (`.needsTheSources` and its neighbors), and the case appears as
    /// skipped · **if it is there and the fence read nothing
    /// anyway**, that is a finding and belongs red.
    @Test("no witness returns silently", .needsTheTests)
    func noWitnessReturnsSilently() throws {
        // The count per file, with the reason in the entry. An entry without a reason
        // would be an exception nobody has looked at.
        let stock: [String: (count: Int, reason: String)] = [
            "ProjectFileIntegrityTests.swift":
                (1, "ein guard INNERHALB eines Fixture-Textes, den ein anderer Zaun liest"),
        ]
        let directory = SourceTree.root.appendingPathComponent("MaerTests")
        var checked = 0
        var found: [String: Int] = [:]
        for url in SourceTree.files(under: directory) where url.pathExtension == "swift" {
            guard let text = try? SourceTree.text(url) else { continue }
            checked += 1
            let hits = text.split(separator: "\n", omittingEmptySubsequences: false).filter {
                let line = $0.trimmingCharacters(in: .whitespaces)
                return line.hasPrefix("guard ") && line.hasSuffix("else { return }")
            }.count
            if hits > 0 { found[url.lastPathComponent] = hits }
        }
        // The same bolt that this fence demands, on itself.
        #expect(checked > 0, "der Zaun hat keine Testdatei gelesen, also misst er nichts")
        let drift = StockDrift.findings(counts: found, stock: stock.mapValues(\.count))
        #expect(drift.isEmpty, "a case returns silently, or a stock above the count: \(drift)")
        // Red probe in the case itself: the searcher would see the form at all.
        let sample = "        guard names.isEmpty else { return }"
        #expect(sample.trimmingCharacters(in: .whitespaces).hasPrefix("guard "))
        #expect(sample.trimmingCharacters(in: .whitespaces).hasSuffix("else { return }"))
    }
}
