// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Synchronization

public enum TreeError: Error, CustomStringConvertible {
    case unreadable(String, String)

    public var description: String {
        switch self {
        case .unreadable(let path, let why): "\(path) was not read: \(why)"
        }
    }
}

/// A source tree: walked once when it is made, each file read once when it
/// is first asked for. All fences share `Tree.shared`.
public final class Tree: Sendable {
    /// The repository this package lies in.
    public static let shared = Tree(root: repositoryRoot)

    /// From `tools/fences/Sources/TreeReader/Tree.swift` up to the root.
    public static let repositoryRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent()

    /// Folders that hold build products or tool state, never sources.
    static let skippedFolders: Set<String> = [
        ".git", ".build", ".swiftpm", ".claude", "build", "DerivedData", "xcuserdata", "__pycache__",
    ]

    public let root: URL
    /// The path of every file below the root, sorted.
    public let paths: [String]
    private let read = Mutex<[String: TreeFile]>([:])
    /// The paths of a choice of folders and extensions: nearly every case
    /// asks for one of a few.
    private let chosen = Mutex<[[String]: [String]]>([:])

    public init(root: URL) {
        self.root = root
        var found: [String] = []
        // Asked by path, the walk answers paths below the root, so no path
        // has to be cut by text. A link is no regular file and is not followed.
        if let walk = FileManager.default.enumerator(atPath: root.path) {
            while let path = walk.nextObject() as? String {
                let kind = walk.fileAttributes?[.type] as? FileAttributeType
                if kind == .typeRegular {
                    found.append(path)
                } else if kind == .typeDirectory, Self.skippedFolders.contains((path as NSString).lastPathComponent) {
                    walk.skipDescendants()
                }
            }
        }
        paths = found.sorted()
    }

    /// One file by its path. A file that is missing or no UTF-8 throws: a
    /// fence that names a file must see it.
    public func file(_ path: String) throws -> TreeFile {
        if let known = read.withLock({ $0[path] }) { return known }
        let data: Data
        do {
            data = try Data(contentsOf: root.appendingPathComponent(path))
        } catch {
            throw TreeError.unreadable(path, "\(error.localizedDescription)")
        }
        guard let text = String(bytes: data, encoding: .utf8) else { throw TreeError.unreadable(path, "no UTF-8") }
        // Two cases at once may both read the file; the first one stays.
        return read.withLock { read in
            if let known = read[path] { return known }
            let file = TreeFile(path: path, text: text)
            read[path] = file
            return file
        }
    }

    public func files(_ paths: [String]) throws -> [TreeFile] {
        try paths.map { try file($0) }
    }

    /// Every file below the folders with one of the extensions. A folder
    /// that is not there gives nothing, which `Fence` reports as red.
    public func files(in folders: [String], extensions: Set<String> = ["swift"]) throws -> [TreeFile] {
        let choice = folders + ["."] + extensions.sorted()
        if let known = chosen.withLock({ $0[choice] }) { return try files(known) }
        let found = paths.filter { path in
            folders.contains { path.hasPrefix($0 + "/") } && extensions.contains((path as NSString).pathExtension)
        }
        chosen.withLock { $0[choice] = found }
        return try files(found)
    }

    /// The Swift files of the app.
    public func sources() throws -> [TreeFile] { try files(in: ["Sources"]) }

    /// The Swift files that ship: the app and its two extensions.
    public func shipped() throws -> [TreeFile] { try files(in: ["Sources", "MaerWidgets", "LiveActivityWidget"]) }
}

extension [TreeFile] {
    /// The file with this path among the ones a rule was given.
    public func at(_ path: String) throws -> TreeFile {
        guard let file = first(where: { $0.path == path }) else { throw TreeError.unreadable(path, "not among the files of the rule") }
        return file
    }
}
