// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import os

/// Whether the sources of this copy lie beside it at all, and what follows.
///
/// The source fences read the repository through `#filePath`. A suite that
/// runs where the repository is not abstains, honestly. A guard at the start
/// of a case would report PASSED there, and a fence that cannot find its
/// sources would say "fine" exactly when it knows nothing.
///
/// **The two cases are kept apart here, and only that makes it honest:**
///
/// - **The sources are missing** is an abstention. A condition BEFORE the
///   run decides it, and the case shows as skipped, not as passed.
/// - **The sources are there and the fence read nothing anyway** is a
///   FINDING. The fence missed its one task, and that is red.
///
/// The same split as on the service side for the ignore file: missing in
/// the image is fine, missing in a working copy is a finding. The question
/// which of the two cases it is gets asked instead of treating both alike.
nonisolated enum SourceTree {
    /// The root of the repository, derived from where THIS file lies.
    static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()

    /// Whether the source folder lies with this copy.
    static var hasSources: Bool {
        FileManager.default.fileExists(atPath: root.appendingPathComponent("Sources").path)
    }

    /// Whether the project file lies with this copy. A question of its own,
    /// because a run without the project file can still have the sources.
    static var hasProjectFile: Bool {
        FileManager.default.fileExists(atPath:
            root.appendingPathComponent("Maer.xcodeproj/project.pbxproj").path)
    }

    /// Whether the test folder lies with this copy. The fence over the
    /// fences reads it, and for the same reason it must not pass silently.
    static var hasTests: Bool {
        FileManager.default.fileExists(atPath: root.appendingPathComponent("MaerTests").path)
    }

    /// Whether the pages of the website lie with this copy (`site`).
    static var hasSite: Bool {
        FileManager.default.fileExists(atPath: root.appendingPathComponent("site").path)
    }

    /// The path below the repository root, built from the path COMPONENTS
    /// after both sides are resolved. The one way the tests name a walked
    /// file; `TestCodeFenceTests` in `tools/fences` holds that no test cuts a path by text.
    ///
    /// **Measured at another machine's gate, not here:** the first version
    /// cut the root off with a string replacement. In a worktree under
    /// `/private/tmp` the file's own path carries the resolved `/private`
    /// while the root from `#filePath` carries the symlink form, so the
    /// replacement matched in the MIDDLE and produced `/privatedocs/EULA.md`.
    /// A name nobody has means the licence exception does not match it, and
    /// the fence then reports the one name that has to stand there. The fence
    /// was green in the tree it was written in and red where releases are
    /// measured.
    static func relativePath(of url: URL) -> String {
        let root = resolvedRootComponents
        let file = url.resolvingSymlinksInPath().pathComponents
        guard file.count > root.count, Array(file.prefix(root.count)) == root else {
            // Not below the root: say the whole path rather than a plausible
            // fragment, because a wrong name is worse than a long one.
            return url.path
        }
        return file.dropFirst(root.count).joined(separator: "/")
    }

    /// The text of a file of the repository, read once per run of the
    /// suite: the fences read the same sources hundreds of times. A file
    /// outside the repository (a witness's own temporary file) is read
    /// fresh every time, because it may change.
    static func text(_ url: URL) throws -> String {
        let path = url.path
        let known = texts.withLock { kept -> String? in
            guard let text = kept.read[path] else { return nil }
            kept.hits += 1
            return text
        }
        if let known { return known }
        let read = try String(contentsOf: url, encoding: .utf8)
        guard liesInTheTree(url) else { return read }
        texts.withLock { $0.read[path] = read }
        return read
    }

    /// How often `text` answered from what it had read before, for the
    /// witness of the cache.
    static var textHits: Int { texts.withLock { $0.hits } }

    private static let resolvedRoot = root.resolvingSymlinksInPath().path
    private static let resolvedRootComponents = root.resolvingSymlinksInPath().pathComponents
    private static let texts = OSAllocatedUnfairLock(initialState: (read: [String: String](), hits: 0))
    private static let walks = OSAllocatedUnfairLock(initialState: [String: [URL]]())

    /// Whether the file or folder lies below the root of the repository.
    private static func liesInTheTree(_ url: URL) -> Bool {
        url.resolvingSymlinksInPath().path.hasPrefix(resolvedRoot + "/")
    }

    /// Every file below `folder`, recursively: the one way a test walks
    /// the tree. A walk that finds nothing records an issue at the caller,
    /// so a fence over a missing folder is red, never a pass over nothing;
    /// only the condition in the case's head (`.needsTheSources` and its
    /// neighbours) turns that into a skip. A folder of the repository is
    /// walked once per run; an empty walk is never kept, and a folder
    /// outside is walked every time.
    static func files(under folder: URL, sourceLocation: SourceLocation = #_sourceLocation) -> [URL] {
        let path = folder.path
        if let known = walks.withLock({ $0[path] }) { return known }
        let found = (FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)?
            .compactMap { $0 as? URL } ?? [])
            .filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
        if found.isEmpty {
            Issue.record("no file below \(relativePath(of: folder)): the walk read nothing", sourceLocation: sourceLocation)
        } else if liesInTheTree(folder) {
            walks.withLock { $0[path] = found }
        }
        return found
    }

    /// The compiled form of a pattern, compiled once per run: the fences ask
    /// the same few patterns on every line of the tree. Nil when it does not
    /// compile; the caller says so.
    static func expression(_ pattern: String) -> NSRegularExpression? {
        if let known = expressions.withLock({ $0[pattern] }) { return known }
        guard let made = try? NSRegularExpression(pattern: pattern) else { return nil }
        expressions.withLock { $0[pattern] = made }
        return made
    }

    private static let expressions = OSAllocatedUnfairLock(initialState: [String: NSRegularExpression]())
}

/// What the fences make of a whole text (its code without comments, its
/// comments), made once per run for each text. The text itself is the key,
/// so a changed text is another one and never meets an older answer; `make`
/// reads nothing but the text. Short texts, the samples of the fences, are
/// made anew each time. Two cases at once may both make the same value; both
/// get the right one.
nonisolated final class TextMemo<Value: Sendable>: Sendable {
    /// Hashed by its length alone, which costs nothing to read; the
    /// comparison of two texts of the same length decides.
    private struct Key: Hashable, Sendable {
        let text: String
        func hash(into hasher: inout Hasher) { hasher.combine(text.utf8.count) }
    }

    private let known = OSAllocatedUnfairLock(initialState: [Key: Value]())
    private let make: @Sendable (String) -> Value

    init(_ make: @escaping @Sendable (String) -> Value) { self.make = make }

    func value(for text: String) -> Value {
        guard text.utf8.count >= 1_000 else { return make(text) }
        let key = Key(text: text)
        if let value = known.withLock({ $0[key] }) { return value }
        let value = make(text)
        known.withLock { $0[key] = value }
        return value
    }
}

/// The one walk is loud: over nothing it records its issue, over files it
/// says nothing and returns each. The two cases of the walk read no tree
/// and carry no condition; the one read reads a source and the count of
/// walks reads the tests, so these two carry theirs.
struct SourceTreeWalkTests {
    @Test("a source of the repository is read once per run, a file outside it every time", .needsTheSources)
    func theSourcesAreReadOnce() throws {
        let file = SourceTree.root.appendingPathComponent("Sources/MaerApp.swift")
        let hits = SourceTree.textHits
        let first = try SourceTree.text(file)
        let second = try SourceTree.text(file)
        #expect(first == second)
        #expect(SourceTree.textHits > hits, "the second read of a source went to the disk")
        let outside = FileManager.default.temporaryDirectory.appendingPathComponent("tree-\(UUID().uuidString).txt")
        defer { try? FileManager.default.removeItem(at: outside) }
        try "one".write(to: outside, atomically: true, encoding: .utf8)
        #expect(try SourceTree.text(outside) == "one")
        try "two".write(to: outside, atomically: true, encoding: .utf8)
        #expect(try SourceTree.text(outside) == "two", "a file outside the repository came from the cache")
        // What is made of a text follows the text: the same one is made
        // once, one that differs in a single letter is made for itself.
        let made = OSAllocatedUnfairLock(initialState: 0)
        let memo = TextMemo<String> { text in
            made.withLock { $0 += 1 }
            return String(text.suffix(1))
        }
        let long = String(repeating: "x", count: 2_000)
        #expect([memo.value(for: long + "a"), memo.value(for: long + "b"), memo.value(for: long + "a")] == ["a", "b", "a"])
        #expect(made.withLock { $0 } == 2, "the same text was made again, or another one was not made")
    }

    @Test("a walk over a folder that does not exist reports an issue")
    func aWalkOverNothingSaysSo() {
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent("no-tree-\(UUID().uuidString)")
        withKnownIssue("the walk over a missing folder records its issue") {
            #expect(SourceTree.files(under: missing).isEmpty)
        }
    }

    @Test("a walk over files reports nothing and returns each, also in subfolders")
    func aWalkOverFilesFindsEach() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("tree-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("inner"), withIntermediateDirectories: true)
        try Data("a".utf8).write(to: folder.appendingPathComponent("a.swift"))
        try Data("b".utf8).write(to: folder.appendingPathComponent("inner/b.swift"))
        #expect(SourceTree.files(under: folder).map(\.lastPathComponent).sorted() == ["a.swift", "b.swift"])
    }
}

extension Trait where Self == ConditionTrait {
    /// The case reads the source tree. Without it, the case is SKIPPED, not
    /// passed.
    static var needsTheSources: Self {
        .enabled(if: SourceTree.hasSources, "die Quellen liegen dieser Kopie nicht bei")
    }

    /// The case reads the project file. The same, one level beside.
    static var needsTheProjectFile: Self {
        .enabled(if: SourceTree.hasProjectFile, "die Projektdatei liegt dieser Kopie nicht bei")
    }

    /// The case reads the test folder, its fixtures too.
    static var needsTheTests: Self {
        .enabled(if: SourceTree.hasTests, "der Testordner liegt dieser Kopie nicht bei")
    }

    /// The case reads the pages of the website.
    static var needsTheSite: Self {
        .enabled(if: SourceTree.hasSite, "die Seiten der Website liegen dieser Kopie nicht bei")
    }
}
#endif
