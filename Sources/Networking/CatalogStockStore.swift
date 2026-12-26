// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import OSLog
import Synchronization

/// Where a kept catalogue stock lives: one file per collection, in
/// Application Support.
///
/// NOT in the defaults. Measured, the five collections are about 103 MB raw
/// and 31 MB compressed; a defaults blob is read and written whole, and the
/// day store already showed what that costs in a hot path. A file per
/// collection is read once, and a collection nobody visits costs nothing.
///
/// Derived data throughout: the lever that clears derived stores removes
/// these files too, and the app falls back to the day store and the
/// placeholder without them.
nonisolated struct CatalogStockStore: Sendable {
    static let shared = CatalogStockStore()

    /// The folder this store keeps its files in, the app's own by default;
    /// a witness hands in its own.
    let folder: URL

    init(folder: URL = CatalogStockStore.directory) { self.folder = folder }

    /// The directory the stocks live in. Not the caches directory: the
    /// system may empty that under pressure, and a stock that vanishes
    /// mid-session would make a surface flicker between two truths.
    static var directory: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory,
                                               in: .userDomainMask)[0]
        return support.appendingPathComponent("CatalogStock", isDirectory: true)
    }

    static func fileURL(surface: String) -> URL { shared.file(surface: surface) }

    func file(surface: String) -> URL {
        // The surface key is ours and carries no path separators, but a
        // stock file must never be able to point outside its directory.
        let safe = surface.replacingOccurrences(of: "/", with: "_")
        return folder.appendingPathComponent("\(safe).json")
    }

    /// The name the new half of a surface's stock is kept under while the old
    /// one stands (the monthly whole fetch).
    static let nextSuffix = CatalogStockSurfaces.nextSuffix
    static func next(of surface: String) -> String { surface + nextSuffix }

    /// How often the file of a surface was read and decoded in this
    /// process. A stock can be 13 MB; a hot path that reads it per
    /// occasion shows here. Read by witnesses.
    private static let loadCounts = Mutex<[String: Int]>([:])
    static func loads(of surface: String) -> Int { loadCounts.withLock { $0[surface] ?? 0 } }

    func load(surface: String) -> CatalogStock? {
        loadDiagnosed(surface: surface).stock
    }

    /// What a read of the file found: the stock, the state of the file, a
    /// healed form where the file holds ids twice, and whether the file
    /// does not decode and is to be set aside. The writes it asks for are
    /// its owner's.
    struct Reading: Sendable {
        var stock: CatalogStock?
        var file: String
        var healed: CatalogStock? = nil
        var setAside = false

        /// A file is there, in its place or aside, and does not read.
        var isUnreadable: Bool { file == "undecodable" }
    }

    /// What the file said: present and decoded, missing, or unreadable.
    /// Without that word an unreadable stock looks exactly like "never
    /// fetched", and the whole collection comes again, silently.
    func loadDiagnosed(surface: String, afterRead: () -> Void = {}) -> Reading {
        let signpost = PerfSignpost.startStep(.catalogStockLoad)
        let loaded = decodeDiagnosed(surface: surface, afterRead: afterRead)
        signpost.end(size: loaded.stock?.entries.count)
        return loaded
    }

    private func decodeDiagnosed(surface: String, afterRead: () -> Void) -> Reading {
        Self.loadCounts.withLock { $0[surface, default: 0] += 1 }
        let url = file(surface: surface)
        // Through the seam: an unreadable stock is kept aside as .corrupt
        // and logged there; the verdict names it, so the surface does not
        // read "undecodable" as "never fetched".
        let ablage = Ablage(directory: url.deletingLastPathComponent())
        let outcome = ablage.loadNow(CatalogStock.self, name: url.lastPathComponent, setsAside: false)
        afterRead()
        switch outcome {
        case .fresh: return Reading(stock: nil, file: "missing")
        case .loaded(let stock):
            // A stock that holds an id twice (a full refetch appended to
            // the old one) is healed here; the read hands the healed form
            // back and its owner writes it.
            let once = CatalogStockRules.deduplicated(stock.entries)
            guard once.count != stock.entries.count else { return Reading(stock: stock, file: "present") }
            var healed = stock
            healed.entries = once
            Logger.library.notice("STOCK \(surface, privacy: .public) held ids twice, healed entries=\(stock.entries.count) to=\(once.count)")
            return Reading(stock: healed, file: "present", healed: healed)
        case .corrupt:
            // Aside only what reads and does not decode; a file that cannot
            // be read now (its protection before the first unlock) stays.
            return Reading(stock: nil, file: "undecodable", setAside: !ablage.liesUnreadInPlace(url.lastPathComponent))
        }
    }

    /// Moves an undecodable stock file aside as `.corrupt`, where the next
    /// read still finds it unreadable instead of never fetched.
    func setAside(surface: String) {
        CorruptStore.preserve(url: file(surface: surface))
    }

    /// Writes through a temporary file and renames. A half-written stock
    /// after a crash would decode as nothing and silently look like "never
    /// fetched", and the next run would pull the whole collection again.
    @discardableResult
    func save(_ stock: CatalogStock) -> Bool {
        // The seam writes through a temporary file and a rename, logs a
        // failure at its one place and throws it here. The stock stays
        // whatever it was; the surface keeps working through the fallback.
        let target = file(surface: stock.surface)
        do {
            try Ablage(directory: target.deletingLastPathComponent())
                .saveNow(stock, name: target.lastPathComponent)
            // The stocks can be fetched again, and they are the largest part
            // of the app's own data: they stay out of backups. Marked on
            // every write, so a directory from before carries it too.
            BackupExclusion.mark(folder, label: "catalog stock")
            return true
        } catch {
            return false
        }
    }

    /// Removes the file of a surface; the new half goes once the stock it
    /// became stands.
    func remove(surface: String) {
        Ablage(directory: folder).removeNow(name: file(surface: surface).lastPathComponent)
    }

    /// The collections that actually hold something, for the witnesses; no
    /// surface reads it.
    func keptSurfaces() -> [String] {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }
            .map { $0.deletingPathExtension().lastPathComponent }
            .sorted()
    }

    /// Removes every kept stock and every unfinished dump. Returns how many
    /// of them went, so the lever can say what it emptied instead of
    /// claiming success. A dump's counters (its total, its empty reads) go
    /// with it, and every file aside (`Ablage.retireAside`), else the
    /// surface read "undecodable" for ever after the lever, not "missing".
    /// A dump that runs meanwhile keeps no further slice on the disk
    /// (`DumpPartial.append(_:after:total:)`) and finishes from memory.
    @discardableResult
    func clear(in directory: URL? = nil) -> Int {
        let directory = directory ?? folder
        let files = (try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil)) ?? []
        var gone = 0
        let dump = CatalogStockFetch.partialSuffix
        for file in files where file.pathExtension == "json" || file.lastPathComponent.hasSuffix(dump) {
            if (try? FileManager.default.removeItem(at: file)) != nil { gone += 1 }
        }
        let ablage = Ablage(directory: directory)
        for file in files where [".total", ".etag", ".empty"].contains(where: { file.lastPathComponent.hasSuffix(dump + $0) }) {
            ablage.removeNow(name: file.lastPathComponent)
        }
        for file in files where file.pathExtension == "corrupt" {
            let name = file.deletingPathExtension().lastPathComponent
            do {
                try ablage.retireAside(name)
            } catch {
                Logger.library.error("CATALOG stock aside not retired name=\(name, privacy: .public) reason=\(String(describing: error), privacy: .public)")
            }
        }
        return gone
    }

    /// Surfaces whose stock nothing reads any more and no device keeps:
    /// `shellac-all` holds the whole 78 rpm collection, past the shelves
    /// whose subjects make that area safe (`ArchiveMusicCatalog.shellacAll`).
    static let retiredSurfaces = ["shellac-all"]

    /// Removes the stock files of retired surfaces, the finished one, its
    /// new half and an unfinished dump with its counters. Runs at every start and costs one
    /// directory read once they are gone; says what it removed.
    @discardableResult
    func removeRetired(_ surfaces: [String] = CatalogStockStore.retiredSurfaces,
                       in directory: URL? = nil) -> Int {
        let directory = directory ?? folder
        // bearable, because a directory that is missing holds no stock to remove
        let files = (try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil)) ?? []
        var gone = 0
        for surface in surfaces {
            let safe = surface.replacingOccurrences(of: "/", with: "_")
            for file in files where file.lastPathComponent == "\(safe).json" || file.lastPathComponent == "\(Self.next(of: safe)).json"
                || file.lastPathComponent.hasPrefix(safe + CatalogStockFetch.partialSuffix) {
                do {
                    try FileManager.default.removeItem(at: file)
                    gone += 1
                } catch {
                    Logger.library.error("CATALOG stock retired file not removed name=\(file.lastPathComponent, privacy: .public) reason=\(String(describing: error), privacy: .public)")
                }
            }
        }
        if gone > 0 {
            Logger.library.notice("CATALOG stock retired surfaces=\(surfaces.joined(separator: ","), privacy: .public) files=\(gone)")
        }
        return gone
    }
}
