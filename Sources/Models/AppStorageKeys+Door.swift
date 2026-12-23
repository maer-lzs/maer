// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import OSLog

/// THE door to the settings and choices. Every read and write of a stored
/// setting or choice goes through here (a fence keeps `UserDefaults.standard`
/// out of the rest of the app; the listening stock and the row stores have
/// doors of their own). The keys stay where they are born, in
/// `AppStorageKeys`, with their class (travels, device, machine); this is
/// the one place that touches the store for them.
///
/// Typed on purpose: a caller says what it expects, and the coercions that
/// used to be repeated at every site (`object(forKey:) as? Float ?? 1.0`)
/// live here once.
nonisolated extension AppStorageKeys {
    // MARK: Reads

    static func bool(_ key: String, default fallback: Bool = false) -> Bool {
        store.object(forKey: key) as? Bool ?? fallback
    }

    static func string(_ key: String) -> String? {
        store.string(forKey: key)
    }

    static func double(_ key: String) -> Double? {
        (store.object(forKey: key) as? NSNumber)?.doubleValue
    }

    static func float(_ key: String) -> Float? {
        (store.object(forKey: key) as? NSNumber)?.floatValue
    }

    /// A stored number as a whole number (`WholeNumber.of`); one the device
    /// cannot count, written by another version or carried from another
    /// device, reads as absent and says so, instead of being cut silently.
    static func int(_ key: String) -> Int? {
        guard let number = store.object(forKey: key) as? NSNumber else { return nil }
        guard let whole = WholeNumber.of(number) else {
            Logger.library.notice("SETTINGS a stored number is no whole number, read as absent")
            return nil
        }
        return whole
    }

    static func stringArray(_ key: String) -> [String]? {
        stringArray(key, defaults: store)
    }

    /// A list of texts from the given defaults: the one read of such a list.
    /// A value of another kind under `key` reads as not set, as before, and
    /// is set aside first (`CorruptStore.setAsideUnlessTexts`) and taken
    /// from `key`, so the read writes once for it and the write after it
    /// cannot replace it in silence. Before, 38 of these reads took it as
    /// an empty list and most wrote the key back over it.
    static func stringArray(_ key: String, defaults: UserDefaults) -> [String]? {
        guard let stored = defaults.object(forKey: key) else { return nil }
        if let texts = stored as? [String] { return texts }
        CorruptStore.setAsideUnlessTexts(defaultsKey: key, defaults: defaults, label: "SETTINGS list of texts \(key)")
        defaults.removeObject(forKey: key)
        return nil
    }

    static func array(_ key: String) -> [Any]? {
        store.array(forKey: key)
    }

    static func dictionary(_ key: String) -> [String: Any]? {
        store.dictionary(forKey: key)
    }

    static func data(_ key: String) -> Data? {
        store.data(forKey: key)
    }

    static func object(_ key: String) -> Any? {
        store.object(forKey: key)
    }

    static func exists(_ key: String) -> Bool {
        store.object(forKey: key) != nil
    }

    /// The store itself, for the pure helpers that take it as a parameter
    /// (a migration over a suite, a witness). Never for a read or a write
    /// at a call site; those go through the functions above.
    static var store: UserDefaults {
        #if DEBUG
        if let own = OwnSettings.store { return own() }
        #endif
        return .standard
    }

    /// The way to `store` as this task sees it, for a detached task it
    /// starts: that one no longer sees a witness's settings by itself.
    static var storeOfThisTask: @Sendable () -> UserDefaults {
        #if DEBUG
        if let own = OwnSettings.store { return own }
        #endif
        return { .standard }
    }

    // MARK: Writes

    /// Writes a value; nil removes the key. A choice that travels is noted
    /// by its own setter (the choice family needs the main actor); this
    /// door is the store, not the messenger.
    static func set(_ value: Any?, for key: String, in defaults: UserDefaults = store) {
        if let value {
            defaults.set(value, forKey: key)
        } else {
            defaults.removeObject(forKey: key)
        }
    }

    static func remove(_ key: String) {
        store.removeObject(forKey: key)
    }

    // MARK: Typed doors per setting, where a coercion or a default is the fact

    /// Skip interval in seconds for the spoken word; 30 when never set. Only
    /// an offered choice reads back (`PlaybackSkip.chosen`): the value travels
    /// between devices, and the player draws and speaks it as a whole number.
    static var skipIntervalValue: Double {
        get { PlaybackSkip.chosen(double(skipInterval), for: .spokenWord) }
        set { set(newValue, for: skipInterval) }
    }

    /// Skip interval in seconds for music; 10 when never set, the same door.
    static var musicSkipIntervalValue: Double {
        get { PlaybackSkip.chosen(double(musicSkipInterval), for: .music) }
        set { set(newValue, for: musicSkipInterval) }
    }

    /// The speed for titles without a rate of their own; 1.0 when never set.
    static var defaultPlaybackRateValue: Float {
        get { float(defaultPlaybackRate) ?? 1.0 }
        set { set(newValue, for: defaultPlaybackRate) }
    }

    static var autoPlayNextInSeriesValue: Bool {
        get { bool(autoPlayNextInSeries) }
        set { set(newValue, for: autoPlayNextInSeries) }
    }

    /// Repeat in music on this device; off when never set.
    static var musicRepeatModeValue: RepeatMode {
        get { RepeatMode.stored(string(musicRepeatMode)) }
        set { set(newValue.rawValue, for: musicRepeatMode) }
    }

    /// The standby pointer: the last played item, or nil.
    static var lastPlayedItemIdValue: String? {
        get { string(lastPlayedItemId) }
        set { set(newValue, for: lastPlayedItemId) }
    }

    /// What this device heard to its end last, or nil.
    static var heardLastItemIdValue: String? {
        get { string(heardLastItemId) }
        set { set(newValue, for: heardLastItemId) }
    }
}

#if DEBUG
/// A witness's settings in place of the app's, for the task that set them
/// and the tasks that task starts; a detached task and an object that took
/// its settings when it was made keep the app's. The app never sets it.
nonisolated enum OwnSettings {
    @TaskLocal static var store: (@Sendable () -> UserDefaults)?
}
#endif
