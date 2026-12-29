// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// Sync class of a persisted user choice. Every stored key declares one at
/// birth. The catalog below is the one place that knows, and a source-scan
/// test keeps it complete (a new key without a class turns the suite red).
nonisolated enum UserChoiceClass {
    /// A judgement about CONTENT. Travels across the person's devices.
    case travels
    /// A deliberate per-device choice (ergonomics, permissions, accounts).
    case device
    /// Machine state, credentials, queues, caches. No user judgement at all.
    case machine
}

/// The classification catalog: every persisted key of the key-bearing files
/// (`AppStorageKeys`, `RadioStore`, `RecentSearches`) and of the types that
/// hold a key under their own constant (`StockOwner`, `ArtworkMemoKey`,
/// `GPodderSync`) with its sync class.
/// A key travels only when it stands here as `travels`; nothing infers it.
nonisolated enum UserChoiceCatalog {

    /// Static keys → class. Literals are the STORED key strings.
    static let statics: [String: UserChoiceClass] = [
        // Travels: sort/filter choices (one mechanic, all media tabs)
        "librarySortOption": .travels,
        "librarySortAscending": .travels,
        "libraryFilterOption": .travels,
        "podcastSortOption": .travels,
        // The sort of the podcast folders, like the books' sort.
        "podcastFoldersSort": .travels,
        "podcastFilterOption": .travels,
        // The tile count of the podcast view, like its sort and filter.
        "podcastTileCountMode": .travels,
        "musicSortOption": .travels,
        // Travels: browse choices
        "radioGenreCountryCodes": .travels,
        "radioChosenCountryCode": .travels,
        "radioChosenCountryName": .travels,
        "radioRegionCountryCode": .travels,
        "radioRegionCountryName": .travels,
        "radioRegionState": .travels,
        // Travels: standby pointer (a POINTER, never a second position
        //   channel; adoption never auto-plays and never adopts a finished id)
        "lastPlayedItemId": .travels,
        // Travels, element-wise (each element is its own statement)
        "radioFavorites": .travels,
        "recentSearches": .travels,
        "continueHiddenMarkers": .travels,
        "premiumMarkedFeeds": .travels,
        "blockedFeedKeys": .travels,
        // The register of server ADDRESSES that once worked: address,
        // service and date, never a credential. The second device
        // offers them under its address fields and signs in itself.
        "knownServers": .travels,
        // The podcast subscriptions, one statement per feed. A
        // device without a podcast server follows the account's list; a
        // device with a server keeps the server as its truth and never
        // applies these, but still notes its own changes for the others.
        "podcastSubscriptions": .travels,

        // What the person CHOSE travels: one account is one person; only
        // downloads and device technique stay behind.
        // Playback preferences are a person's habits, not a device's.
        "skipInterval": .travels,
        "musicSkipInterval": .travels,
        "defaultPlaybackRate": .travels,
        "smartRewind": .travels,
        "autoPlayNextInSeries": .travels,
        // The duration the sleep timer was last started with. It belongs to
        // the situation a device is used in, not to the person: half an hour
        // on the bedside phone says nothing about the tablet in the kitchen.
        "sleepTimerLastMinutes": .device,
        // Repeat in music belongs to this device, like shuffle.
        "musicRepeatMode": .device,
        // What this device heard to its end, for its own idle mini player.
        // It rests with its person at a change of the sync account.
        "heardLastItemId": .device,
        // The rating prompt: its mark and the date of its last showing
        // belong to the device it was shown on.
        "reviewPromptDue": .device,
        "reviewPromptLastShown": .device,
        // The words of the tab bar fit one screen and not another.
        "tabBarWords": .device,
        // What this device did when podcast lists became folders: its own
        // Up Next and its own notice.
        "podcastFoldersEnqueued": .device,
        "podcastFoldersNoticePending": .device,
        // The sync queue's hold and owed forgets of an account switch: this
        // device's queue only.
        "syncQueueHeldServers": .device,
        "syncQueueOwedForgets": .device,
        // The hint to suggest folders, put away on this device only.
        "smartFoldersHintDismissed": .device,
        // When each playlist was last heard, for Listen Again: travels
        // element-wise like the last-heard stations, one statement per list
        // with its moment as its time (`playlistPlay.<id>`).
        "playlistPlays": .travels,
        // Which server this device wrote its own rows of a Subsonic title
        // under; another device reaches the server by another address.
        "musicServerStamps": .device,
        // The sound filter per output device. A Bluetooth device is paired
        // with one phone, and its id there names it for that phone only.
        "soundBook": .device,
        // Which shows a person does not want to see is that person's
        // choice; the kept browsed episodes behind it stay local, so the
        // other device applies the choice to what IT heard.
        "coListenedHidden": .travels,
        // The card and the import ticks describe this device's state.
        "nextStepsDismissed": .device,
        "foreignImportsDone": .device,
        // Appearance is a person's choice, not a device's.
        "appearanceOverride": .travels,
        "bottomBarAccent": .travels,
        // Which tabs a person wants is the same on both devices.
        "audiobooksTabEnabled": .travels,
        "podcastsTabEnabled": .travels,
        "musicTabEnabled": .travels,
        "radioTabEnabled": .travels,
        // Which sources a person allows travels; the CREDENTIALS behind
        // them stay per device (keychain, machine class), so a device
        // without an account simply has nothing to ask.
        "radioEnabled": .travels,
        "subsonicEnabled": .travels,
        "jellyfinEnabled": .travels,
        "rssEnabled": .travels,
        "pinchflatEnabled": .travels,
        "absPodcastsEnabled": .travels,
        "absAudiobooksEnabled": .travels,
        "gpodderEnabled": .travels,
        "gpodderSyncsPremiumFeeds": .travels,
        // Whether this device runs without a server is its own state.
        "serverlessMode": .device,
        // What a person allows the app to ask the net for, and in which
        // languages: a stance, not a device property.
        "homeRecommendations": .travels,
        "suggestionLanguages": .travels,
        "appleCatalogEnabled": .travels,
        "radioLogoChainEnabled": .travels,
        "musicArtistImagesOnline": .travels,
        "musicLyricsOnlineLookup": .travels,
        "musicHighResCovers": .travels,
        "librivoxRowsEnabled": .travels,
        "archivePopularEnabled": .travels,
        "jamendoRowEnabled": .travels,
        "freeClassicalEnabled": .travels,
        "netlabelsRowEnabled": .travels,
        "shellacRowsEnabled": .travels,
        "freeAudiobooksEnabled": .travels,
        // The two-question rebuild (source allowed x row visible): both
        // halves are choices and travel with the rest.
        "gutenbergSourceEnabled": .travels,
        "podcastIndexSourceEnabled": .travels,
        "feedArtworkSourceEnabled": .travels,
        "rowHomeDiscoverMusicVisible": .travels,
        "rowHomeRecentlyAddedVisible": .travels,
        "rowHomeDiscoverBooksVisible": .travels,
        "rowHomeRediscoverVisible": .travels,
        "rowBooksChartsVisible": .travels,
        "podcastsPinchflatInSubscriptions": .travels,
        "podcastsPremiumInSubscriptions": .travels,
        "rowBooksRecentVisible": .travels,
        "jamendoRowVisible": .travels,
        "musopenSourceEnabled": .travels,
        "musopenRowVisible": .travels,
        "rowPodcastsRadioPlaysVisible": .travels,
        "rowPodcastsRecommendedVisible": .travels,
        "rowRadioCatalogVisible": .travels,
        // What stays with the device, each for a stated reason: the
        // cellular warning belongs to THIS device's connection, drive mode
        // to the car it pairs with, the sync switch is the switch that
        // decides travelling itself (it can never travel, or one device
        // would switch off the other), the notification permission is
        // granted per device, the selected tab is a window state, and the
        // feeds needing a sign-in describe what is missing HERE.
        "warnCellularDownload": .device,
        "driveModeCarRouteUID": .device,
        "driveModeCarRouteName": .device,
        "driveModeAutoStart": .device,
        "podcastICloudSync": .device,
        // The SWITCH is the person's intent and travels; the iOS
        // permission behind it belongs to the device and is asked for
        // there. A device that cannot notify says so
        // at the switch instead of sending nothing.
        "podcastNewEpisodeNotifications": .travels,
        // The value for all shows travels like the per-show value it
        // stands behind.
        "podcastInboxModeAll": .travels,
        // Where new episodes go in Up Next travels like "Show in New
        // Episodes"; Up Next itself and the moment the choice went on stay
        // on the device that fills its own queue.
        "podcastUpNextAddAll": .travels,
        "podcastUpNextAddAllSince": .device,
        // Automatic downloads stay on the device that downloads, for all
        // shows as for each show: whether they run and
        // how many they keep. The direction is how the person listens and
        // travels. The one value of the builds before
        // is only read. Named here so it is read, not assumed.
        "podcastAutoDownloadModeAll": .device,
        "podcastAutoDownloadSinceAll": .device,
        "podcastAutoDownloadOnAll": .device,
        "podcastAutoDownloadKeepAll": .device,
        "podcastAutoDownloadDirectionAll": .travels,
        "playedTailSeconds": .travels,
        "podcastAutoDownloadedIds": .machine,
        // The downloads paused by hand on THIS device: a pause is about this
        // device's download and must not stop another device's own.
        "downloadsPausedByHand": .machine,
        "downloadsFailedByHand": .machine,
        // Downloading audiobooks while you listen stays on the device that
        // downloads, as the podcast downloads for all shows do; what it
        // downloaded itself is that device's own record.
        "audiobookPreloadEnabled": .device,
        "audiobookPreloadBudgetGB": .device,
        "audiobookPreloadNextInSeries": .device,
        "audiobookAutoDownloadedIds": .machine,
        "lastSelectedTab": .device,
        "podcastAutoSaveOnPlay": .travels,
        "podcastSubscribeToServer": .travels,
        "podcastFeedsNeedingSignIn": .device,
        // What this device could not read is its own mechanics.
        "podcastServerUncheckedFeeds": .machine,
        // The free twin's search, the No to its offer and the paid address
        // left for it stay here: each device asks its own directory, answers
        // its own question, and the paid address carries a token.
        "podcastFreeTwinSearched": .device,
        "podcastFreeTwinDeclined": .device,
        "podcastPaidTwin": .device,
        // Refused refreshes are measured per device: one device's
        // expired link says nothing about another's.
        "podcastFeedRefusals": .device,
        // Stations a person entered by hand travel element by element
        // (`radioManual.<id>`), like the favourites: the list itself is
        // never a scalar, so the KEY stays out of the travelling scalars
        // while its CONTENT travels. The chosen stream variant of a
        // station travels the same way (`radioVariant.<key>`).
        "radioManualStations": .travels,
        "radioVariantSelection": .travels,

        // Machine: credentials/accounts
        "podcastIndexKey": .machine,
        "podcastIndexSecret": .machine,
        "gpodderServerURL": .machine,
        "gpodderUsername": .machine,
        "gpodderUnsubscribesSpent": .machine,
        "subsonicServerURL": .machine,
        "subsonicUsername": .machine,
        "subsonicKeyFieldMoved": .machine,
        "subsonicPortKeysMoved": .machine,
        "jellyfinServerURL": .machine,
        "jellyfinUsername": .machine,
        "pinchflatServerURL": .machine,
        "jellyfinUserId": .machine,
        "jellyfinDeviceId": .machine,
        "jellyfinLeftUsers": .machine,
        "jamendoClientId": .machine,
        "maerSyncURL": .machine,
        "maerSyncOwner": .machine,
        // Device: this device signed out of the sync service at these
        // addresses; a sign-in on another device does not sign this one in.
        "maerSyncSignedOut": .device,
        // Device: the public plain http addresses the person agreed to send
        // to on this device; it decides what leaves this device, and another
        // device asks its own question.
        "cleartextConsents": .device,
        "cleartextConsentsSeeded": .device,
        "cleartextSignedInServerSeeded": .device,
        "cleartextFeedConsentsSeeded": .device,
        "cleartextFeedStepSince": .device,
        // Device: the Audiobookshelf servers this device transfers private
        // feeds to; it decides what leaves this device.
        "absPrivateFeedsServers": .device,
        // Machine: sync/queue state
        "pendingBookmarkOps": .machine,
        "refusedBookmarkOps": .machine,
        "unreadableBookmarkOps": .machine,
        "rescuedBookmarkAside": .machine,
        "absPendingPlayedWrites": .machine,
        "absPendingPlayedMoments": .machine,
        "gpodderEpisodeSince": .machine,
        "gpodderLastEpisodePush": .machine, "gpodderSentServerStands": .machine,
        "gpodderLastSyncedFeeds": .machine,
        // Keys a type holds under its own constant: the last gpodder report,
        // the owner of the stock on this device, the memo of resolved covers.
        "gpodderLastReport": .machine,
        "maerSyncStockOwner": .machine,
        "maerSyncStockServices": .machine,
        ArtworkMemoKey.name: .machine,
        "gpodderPendingRemoveLocal": .machine,
        "gpodderPendingRemoveServer": .machine,
        "gpodderHeldAddresses": .machine,
        "gpodderHeldApart": .machine,
        "gpodderLeftOnServer": .machine,
        "gpodderDeviceRegisteredFor": .machine,
        "gpodderNextcloudAddress": .machine,
        "gpodderRefusedSignIn": .machine,
        "gpodderParkedActions": .machine,
        "gpodderUserRemovedFeeds": .machine,
        "gpodderUnsubscribes": .machine,
        "cloudQuotaViolationAt": .machine,
        "pendingDownloadDestinations": .machine,
        "serverHeaderBases": .machine,
        "serverGateBases": .machine,
        "serverHeaderMoments": .machine,
        "iCloudAwayFeeds": .machine,
        "iCloudAwayHeaders": .machine,
        "absSignedInServer": .machine,
        "absSignedInUser": .machine,
        "absUserByServer": .machine,
        "absAddressMoves": .machine,
        "namedServerAddresses": .machine,
        "absLeftUsers": .machine,
        "absMovedMarks": .machine,
        "absAccountChanges": .machine,
        "absSignedInName": .machine,
        "absUserUnanswered": .machine,
        "absPersonOpenSince": .machine,
        "absSignInUnfinished": .machine,
        "syncQueueLeftAccounts": .machine,
        "runningPlays": .machine,
        "heldStands": .machine,
        "heldStandsReviewed": .machine,
        "heldStandsSince": .machine,
        "oldStands": .machine,
        "oldStandsUntil": .machine,
        "unnamedStands": .machine,
        "absServerSwitchedAt": .machine,
        "searchBooksOwed": .machine,
        "searchBooksOldSignOut": .machine,
        // Machine: migration/repair markers
        "listenLogBackfilled": .machine,
        // Machine: setup state and derived caches
        "selectedLibraryId": .machine,
        "libraryInPlaceOfChosen": .machine,
        "subsonicContentType": .machine,
        "subsonicServesMusic": .machine,
        "subsonicServesAudiobooks": .machine,
        "subsonicLibraries": .machine,
        "subsonicLibraryAssignment": .machine,
        // The books library this server reported, measured per device and
        // never chosen, so it stays home like the other derived caches.
        "jellyfinBooksViewId": .machine,
        "librivoxImportLibraryId": .machine,
        "librivoxImportFolderId": .machine,
        "pinchflatMirroredFeedKeys": .machine,
        "radioRegionQueryNames": .machine,
        "radioNationalCountryCode": .machine,
        "catalogMixLastShown": .machine,
        // Travels, element-wise: one statement per station heard, the play
        // moment as its time, a removal as its tombstone.
        "radioRecents": .travels,
        "radioRecentTimes": .travels,
        "radioPlayCounts": .machine,
        "radioMostPlayedStations": .machine,
        "radioDiscoveryCache": .machine,
        "userChoiceStamps": .machine,
    ]

    /// The travelling tab and source switches whose change here goes
    /// through the one door of the sources (settings and the source map):
    /// an adopted one takes the same door, or the clients stay as they were
    /// until the next foreground.
    static let sourceSwitches: Set<String> = [
        "audiobooksTabEnabled", "podcastsTabEnabled", "musicTabEnabled", "radioTabEnabled",
        "absAudiobooksEnabled", "absPodcastsEnabled", "rssEnabled", "subsonicEnabled",
        "jellyfinEnabled", "radioEnabled",
    ]

    /// Whether an adoption of these keys changes which sources are active.
    static func touchesSources(_ keys: [String]) -> Bool {
        keys.contains { sourceSwitches.contains($0) }
    }

    /// Whether an adoption of these keys changes a list of stations: the
    /// favourites, the stations entered by hand, the recents.
    static func touchesStations(_ keys: [String]) -> Bool {
        let lists: Set<String> = [RadioStore.favoritesKey, RadioStore.manualKey, RadioStore.recentsKey, RadioStore.mostPlayedKey]
        return keys.contains { lists.contains($0) || $0.hasPrefix(manualStationPrefix) }
    }

    /// Dynamic key families (`<prefix><id>`) → class.
    static let prefixes: [String: UserChoiceClass] = [
        AppStorageKeys.playbackRatePrefix: .travels,
        "playedTail.": .travels,
        // The free feed of a paid show: an address, the same on every device.
        "podcastFreeTwin.": .travels,
        "podcastInboxMode.": .travels,
        "podcastUpNextAdd.": .travels,
        "podcastUpNextAddSince.": .device,
        "podcastNotify.": .travels,
        // Every per-show setting travels; the show rate was the one
        // device-class exception without a stated reason, and the rate
        // per title travels already.
        "podcastShowRate.": .travels,
        // Sort and filter of one show page are chosen like the tab's sort,
        // and the tab's travels. The id is the feed hash or the server's
        // item id, the same on every device.
        "podcastSort.": .travels,
        // The three settings of a podcast folder travel with the folder.
        "folderStart.": .travels,
        "folderCount.": .travels,
        "folderOrder.": .travels,
        "podcastFilter.": .travels,
        // What a Subsonic server said about itself, kept per server: the
        // API version, the negotiated sign-in mode, the reported type and
        // version. Each device asks its server itself.
        "subsonicApiVersion.": .machine,
        "subsonicSignIn.": .machine,
        "subsonicKeyOffered.": .machine,
        "subsonicType.": .machine,
        "subsonicServerVersion.": .machine,
        // Whether it gave this user bookmarks once.
        "subsonicBookmarks.": .machine,
        "navidromeRekeyed.": .machine,
        // The automatism per show: on or off and the count stay on the
        // device, like their values for all shows; the direction travels;
        // its last error is the device's own state.
        "podcastAutoDownload.": .device,
        "podcastAutoDownloadMode.": .device,
        "podcastAutoDownloadSince.": .device,
        "podcastAutoDownloadKeep.": .device,
        "podcastAutoDownloadDirection.": .travels,
        "podcastAutoDownloadError.": .machine,
        "localPosition.": .machine,
        "flushedPosition.": .machine,
        "jumpRing.": .machine,
        // The last bytes of a sync document this device could not read, set
        // aside here.
        "maerSyncDocument.": .machine,
        // A typed address and user not signed in yet (SourceDraft), like the
        // stored address and user of a source: stays on this device.
        "sourceDraft.": .machine,
    ]

    /// The travelling static SCALARS (element-wise families are handled by
    /// their group namespaces below, not as whole-value scalars).
    static let travelingScalars: [String] = [
        "librarySortOption", "librarySortAscending", "libraryFilterOption",
        "podcastSortOption", "podcastFilterOption", "musicSortOption",
        "podcastFoldersSort", "podcastTileCountMode",
        "radioGenreCountryCodes",
        "radioChosenCountryCode", "radioChosenCountryName",
        "radioRegionCountryCode", "radioRegionCountryName", "radioRegionState",
        "lastPlayedItemId",
        // What the person chose is the same on both
        // devices. Playback habits, appearance, which tabs and sources and
        // rows they want, what the app may ask the net, and the per-show
        // behaviour switches.
        "skipInterval", "musicSkipInterval", "defaultPlaybackRate",
        "smartRewind", "autoPlayNextInSeries",
        "appearanceOverride", "bottomBarAccent",
        "audiobooksTabEnabled", "podcastsTabEnabled", "musicTabEnabled", "radioTabEnabled",
        "radioEnabled", "subsonicEnabled", "jellyfinEnabled", "rssEnabled",
        "pinchflatEnabled", "absPodcastsEnabled", "absAudiobooksEnabled",
        "gpodderEnabled", "gpodderSyncsPremiumFeeds",
        "homeRecommendations", "suggestionLanguages", "appleCatalogEnabled",
        "radioLogoChainEnabled", "musicArtistImagesOnline", "musicLyricsOnlineLookup",
        "musicHighResCovers", "librivoxRowsEnabled", "archivePopularEnabled",
        "jamendoRowEnabled", "freeClassicalEnabled", "netlabelsRowEnabled",
        "shellacRowsEnabled", "freeAudiobooksEnabled",
        "gutenbergSourceEnabled", "podcastIndexSourceEnabled", "feedArtworkSourceEnabled",
        "rowHomeDiscoverMusicVisible", "rowHomeRecentlyAddedVisible", "rowBooksRecentVisible",
        "jamendoRowVisible", "musopenSourceEnabled", "musopenRowVisible", "rowPodcastsRadioPlaysVisible", "rowPodcastsRecommendedVisible",
        "rowRadioCatalogVisible", "rowHomeDiscoverBooksVisible", "rowHomeRediscoverVisible",
        "rowBooksChartsVisible", "podcastsPinchflatInSubscriptions", "podcastsPremiumInSubscriptions",
        "coListenedHidden", "podcastAutoSaveOnPlay", "podcastSubscribeToServer",
        "podcastNewEpisodeNotifications",
        "podcastInboxModeAll", "podcastAutoDownloadDirectionAll", "playedTailSeconds",
        "podcastUpNextAddAll",
    ]

    static let travelingPrefixes: [String] = [
        AppStorageKeys.playbackRatePrefix, "podcastInboxMode.", "podcastUpNextAdd.", "podcastNotify.",
        "podcastShowRate.", "podcastSort.", "podcastFilter.", "podcastAutoDownloadDirection.",
        "playedTail.", "podcastFreeTwin.",
        "folderStart.", "folderCount.", "folderOrder.",
    ]

    /// Choices that used to travel and whose feature is gone. Leaving the
    /// catalog is not enough: the cloud document still carries them, and a
    /// device without a local value would adopt them back as a plain value.
    /// So a reconcile takes them out of the document the way the overflow
    /// of rates goes (removed, never a tombstone), and the device forgets
    /// them locally. Nothing is written for them that could travel.
    /// The episode limit per show and for all shows: no count takes an
    /// episode out of a show any more. The master switch of the free
    /// catalogues: each catalogue has its own switch, and nothing reads it.
    static let retiredScalars: [String] = ["podcastEpisodeLimitAll", "freeCatalogsMasterEnabled"]
    static let retiredPrefixes: [String] = ["podcastEpisodeLimit."]

    static func isRetired(_ key: String) -> Bool {
        retiredScalars.contains(key) || retiredPrefixes.contains { key.hasPrefix($0) }
    }

    /// `subscription.<feedKey>` ⇒ the feed address, stamped with the
    /// moment of subscribing; a tombstone is the unsubscribe. The travel
    /// form of the subscription list for devices without a podcast server.
    static let subscriptionPrefix = "subscription."

    // Cloud namespaces of the element-wise families. Distinct from every
    // stored defaults key, so blob keys never collide with scalar keys.
    static let favoritePrefix = "radioFavorite."
    /// `radioRecent.<station id>` ⇒ the station, stamped with the moment it
    /// was played; a tombstone is the removal from "Listen Again".
    static let recentStationPrefix = "radioRecent."
    /// `playlistPlay.<list id>` ⇒ the moment a list was last heard, in ms,
    /// stamped with that moment, like the last-heard stations.
    static let playlistPlayPrefix = "playlistPlay."
    /// `radioManual.<station id>` ⇒ the station a person entered by hand,
    /// stamped with the moment they added it; a tombstone is the removal.
    /// The list is a choice like the favourites, so it travels the same
    /// way, element by element instead of as a blob.
    static let manualStationPrefix = "radioManual."
    /// `radioVariant.<variant key>` ⇒ the chosen stream address of a
    /// station; a tombstone means "back to the catalogue's best".
    static let variantPrefix = "radioVariant."
    static let searchPrefix = "recentSearch."
    static let hiddenPrefix = "continueHidden."
    static let premiumMarkPrefix = "premiumMark."
    static let feedBlockPrefix = "feedBlock."
    /// `hiddenShow.<feed key>` ⇒ a co-listened show the person hid. The
    /// whole list travels beside them as the scalar `coListenedHidden`, for
    /// builds that know only that (`UserChoiceMerge.decideRepeated`).
    static let hiddenShowPrefix = "hiddenShow."
    /// `knownServer.<service>|<url>` ⇒ the date it last worked.
    static let knownServerPrefix = "knownServer."

    /// Whether a key names a known server by an address with a login in it
    /// (`name:password@host`), as earlier builds wrote it. The key itself is
    /// the secret, so its tombstone would keep it: such a key never travels,
    /// as a value or as a removal, and leaves the document whole. Pure.
    static func carriesLogin(cloudKey key: String) -> Bool {
        guard key.hasPrefix(knownServerPrefix), let bar = key.firstIndex(of: "|") else { return false }
        let address = String(key[key.index(after: bar)...])
        return KnownServers.withoutSignIn(address) != address
    }

    /// The harness seeds a library into a simulator: stations, albums,
    /// shows. Such an entry once reached a real account, and a seeded
    /// station stood among a person's own ones.
    ///
    /// The forms are ANCHORED, because the consequence is a deletion. An
    /// rss id carries the episode's whole address (`rss:<hash>:https://…`),
    /// so an unanchored "seed-book" would have matched a real show at
    /// `example.org/seed-book-club/ep1` and silently dropped its stand.
    /// The same class as "Crimea" matching "crime", with a deletion at the
    /// end of it.
    ///
    /// A seed id starts with its namespace, and only such an id is a seed.
    /// The bare names the harness gives library items (`seed-book-1`) are
    /// none: a real title or a search can be called so, and
    /// the consequence is a deletion on every device. A harness that puts a
    /// bare name into a family that travels gives it a namespace there; the
    /// app makes no exception.
    static let harnessSeedPrefixes = ["radio:manual:seed-", "radio:rb:seed-",
                                      "sub:album:seed-", "sub:song:seed-", "sub:playlist:seed-",
                                      "lva:seed-", "lv:seed-", "rss:seed:", "abspod:seed-"]

    /// Is this id a leftover of the harness? Asked on both directions of
    /// the reconcile: such an entry never travels out and never comes in.
    static func isHarnessSeed(id: String) -> Bool {
        harnessSeedPrefixes.contains { id.hasPrefix($0) }
    }

    /// The family a cloud key belongs to, the part a line may name; nil
    /// outside the families.
    static func family(ofCloudKey key: String) -> String? {
        familyPrefixes.first { key.hasPrefix($0) }
    }

    /// Every family prefix of the catalog, the list the seed question strips.
    /// It knew eight of the ten: a seeded hand-entered station or variant
    /// (`radioManual.`, `radioVariant.`) came in from the document as a
    /// person's own. A fence holds every prefix of this type in the list.
    static let familyPrefixes = [subscriptionPrefix, favoritePrefix, recentStationPrefix,
                                 manualStationPrefix, variantPrefix, searchPrefix, hiddenPrefix,
                                 premiumMarkPrefix, feedBlockPrefix, hiddenShowPrefix, knownServerPrefix,
                                 playlistPlayPrefix]

    /// Whether a key of the document travels: a travelling scalar, a
    /// travelling prefix or a family of `familyPrefixes`. The one rule a
    /// round asks, the tombstones too, and no second list beside the
    /// catalogue: a list kept by hand beside it missed `radioVariant.`, and
    /// a chosen variant stopped travelling. Pure.
    static func travels(cloudKey key: String) -> Bool {
        if carriesLogin(cloudKey: key) { return false }
        if travelingScalars.contains(key) { return true }
        if travelingPrefixes.contains(where: { key.hasPrefix($0) }) { return true }
        return familyPrefixes.contains { key.hasPrefix($0) }
    }

    /// The same question for a cloud key: the id stands behind the
    /// family's prefix, so the prefix is stripped before asking. Asking
    /// the whole key would have missed the anchor.
    static func isHarnessSeed(cloudKey key: String) -> Bool {
        for family in familyPrefixes where key.hasPrefix(family) {
            return isHarnessSeed(id: String(key.dropFirst(family.count)))
        }
        return isHarnessSeed(id: key)
    }

    /// The blob keeps at most this many `playbackRate.` STATEMENTS (newest by
    /// event time win). A title that moved to Navidrome's new ids says one
    /// thing under two keys, so while a moved stock carries both, the blob
    /// can hold up to twice as many keys (about 78 KB instead of 39 KB at the
    /// measured 78 bytes per key), well inside the shared 1 MB budget.
    /// Per-title rates are unbounded locally. Precedent: the statistics item
    /// pot's top-500.
    static let playbackRateCap = 500
}

/// One cloud statement: a value with the EVENT time of the user action that
/// produced it, or a tombstone ("deliberately cleared") with that event time.
/// "Never set" is the ABSENCE of an entry. The difference the merge lives on.
nonisolated struct UserChoiceEntry: Equatable {
    /// nil = tombstone, unless `unknownKind`.
    var value: UserChoiceValue?
    /// Event time in ms since 1970. 0 = pre-family stock (set at an unknown
    /// time): loses against every real action, wins against nothing.
    var t: Double
    /// The entry carries a value of a kind this build cannot read (a newer
    /// build wrote it). It is neither a value nor a tombstone: the merge
    /// decides over it by time but never applies it, and the carriers pass
    /// it on as they received it.
    var unknownKind = false

    /// The keys under which a carrier keeps an entry of an unknown kind in
    /// the blob exactly as it arrived: the service's tagged value, the
    /// cloud record's payload. The key-value blob keeps it under "v".
    static let rawWireKey = "rawWire"
    static let rawRecordKey = "rawRecord"

    /// Plist form for the KVS blob: ["t": ms] + ("v" when not a tombstone).
    /// Never built for an entry of an unknown kind, which travels raw.
    var plist: [String: Any] {
        var out: [String: Any] = ["t": t]
        if let value { out["v"] = value.plist }
        return out
    }

    static func from(plist: Any?) -> UserChoiceEntry? {
        guard let dict = plist as? [String: Any],
              let t = (dict["t"] as? NSNumber)?.doubleValue else { return nil }
        if dict[rawWireKey] != nil || dict[rawRecordKey] != nil {
            return UserChoiceEntry(value: nil, t: t, unknownKind: true)
        }
        let read = UserChoiceValue.read(plist: dict["v"])
        return UserChoiceEntry(value: read.value, t: t, unknownKind: read.unknown)
    }
}

/// The plist scalar types a choice can hold. Typed (not `Any`) so equality is
/// honest. NSNumber blurs Bool/Int, and the merge's equal-value guard must
/// not mistake `1` for `true`.
nonisolated enum UserChoiceValue: Equatable {
    case string(String)
    case bool(Bool)
    case int(Int)
    case double(Double)
    case stringList([String])
    case data(Data)

    var plist: Any {
        switch self {
        case .string(let v): return v
        case .bool(let v): return v
        case .int(let v): return v
        case .double(let v): return v
        case .stringList(let v): return v
        case .data(let v): return v
        }
    }

    /// The value as a number, a whole one too; nil for every other kind.
    var number: Double? {
        switch self {
        case .double(let v): return v
        case .int(let v): return Double(v)
        default: return nil
        }
    }

    /// The value as text; nil for every other kind.
    var text: String? {
        if case .string(let v) = self { return v }
        return nil
    }

    static func from(plist: Any?) -> UserChoiceValue? {
        switch plist {
        case nil: return nil
        case let v as String: return .string(v)
        case let v as Data: return .data(v)
        case let v as [String]: return .stringList(v)
        case let v as NSNumber:
            // CFBoolean is its own type. Every other NSNumber is numeric.
            if CFGetTypeID(v) == CFBooleanGetTypeID() { return .bool(v.boolValue) }
            if let i = v as? Int, v.doubleValue == Double(i),
               !String(cString: v.objCType).contains("d") { return .int(i) }
            return .double(v.doubleValue)
        default: return nil
        }
    }

    /// Three answers where `from` has two: nothing there, a value, or
    /// something there of a kind this build does not know. Only the last
    /// sets `unknown`, so "not there" and "not readable" stay apart.
    static func read(plist: Any?) -> (value: UserChoiceValue?, unknown: Bool) {
        guard let plist else { return (nil, false) }
        if let value = from(plist: plist) { return (value, false) }
        return (nil, true)
    }
}

/// The pure merge core: one decision per key, no store access, fully
/// unit-testable. Event-time semantics: the last USER action wins; sync and
/// restore times never stamp (the reviver lesson, applied to choices).
nonisolated enum UserChoiceMerge {

    enum Decision: Equatable {
        /// Cloud is newer. Write its value (or clear on tombstone) locally.
        case adopt
        /// Same value on both sides, cloud stamp newer. Align the local
        /// stamp, touch nothing else (prevents stamp ping-pong).
        case adoptStampOnly
        /// Local is newer (or cloud has nothing). Write the local statement
        /// to the blob with its event time.
        case push(Double)
        case none
    }

    /// The subscriptions as one reconcile finds them, counted, never named.
    struct SubscriptionCount: Equatable {
        /// Held on this device; nil while the store has not loaded.
        let local: Int?
        /// Subscribed in the document.
        let document: Int
        /// Unsubscribed in the document (tombstones).
        let removed: Int
        /// Subscribed in the document and not held here; nil when `local`
        /// is unknown. A feed that travels and is not followed shows here.
        let unheld: Int?
        /// What `decide` says for each of the unheld ones: only `adopt`
        /// hands a feed to the store, every other answer keeps it away.
        var adopt = 0, push = 0, stampOnly = 0, none = 0
    }

    /// Counts what the document says about subscriptions against what this
    /// device holds, so a subscription that does not arrive can be told
    /// apart from one that never left, and says per unheld one what the
    /// merge decides for it.
    static func subscriptionCount(local: Set<String>?, localEntries: [String: UserChoiceEntry],
                                  blob: [String: Any]) -> SubscriptionCount {
        var subscribed: [String: UserChoiceEntry] = [:]
        var removed = 0
        for (key, raw) in blob where key.hasPrefix(UserChoiceCatalog.subscriptionPrefix) {
            guard let entry = UserChoiceEntry.from(plist: raw), !entry.unknownKind else { continue }
            switch ChoiceStatement.read(entry, \.text) {
            case .value: subscribed[String(key.dropFirst(UserChoiceCatalog.subscriptionPrefix.count))] = entry
            case .tombstone: removed += 1
            // Neither: a statement this build cannot read says nothing.
            case .unreadable: continue
            }
        }
        var count = SubscriptionCount(local: local?.count, document: subscribed.count, removed: removed,
                                      unheld: local.map { Set(subscribed.keys).subtracting($0).count })
        guard let local else { return count }
        for (feedKey, cloud) in subscribed where !local.contains(feedKey) {
            switch decide(local: localEntries[UserChoiceCatalog.subscriptionPrefix + feedKey], cloud: cloud) {
            case .adopt: count.adopt += 1
            case .push: count.push += 1
            case .adoptStampOnly: count.stampOnly += 1
            case .none: count.none += 1
            }
        }
        return count
    }

    /// The whole list of the hidden shows. Their statements decide which are
    /// hidden, and the list only repeats them for builds without statements:
    /// it is never adopted over the one here, and where the document's
    /// differs the one here is written over it, a moment newer than it.
    static func decideRepeated(local: UserChoiceEntry?, cloud: UserChoiceEntry?) -> Decision {
        if let local, let cloud, local.value != nil, !cloud.unknownKind,
           local.value != cloud.value, cloud.t >= local.t {
            return .push(cloud.t + 1)
        }
        let decision = decide(local: local, cloud: cloud)
        return decision == .adopt ? .none : decision
    }

    /// The hidden shows of this device joined with the ones a whole list
    /// names, except those whose own statement was taken back.
    static func hiddenShows(here: Set<String>, listed: [String], statement: (String) -> UserChoiceEntry?) -> Set<String> {
        here.union(listed.filter { show in
            guard let entry = statement(show) else { return true }
            return entry.value != nil || entry.unknownKind
        })
    }

    /// `local` is nil when the key was NEVER set locally (no value, no stamp).
    /// A local tombstone is an entry with `value == nil` and the clear's time.
    static func decide(local: UserChoiceEntry?, cloud: UserChoiceEntry?) -> Decision {
        switch (local, cloud) {
        case (nil, nil):
            return .none
        case (let l?, nil):
            return .push(l.t)
        case (nil, let c?):
            // An entry of an unknown kind cannot be applied; it holds its
            // key and stays in the document as it is.
            return c.unknownKind ? .none : .adopt
        case (let l?, let c?) where c.unknownKind:
            // Decided by time like every entry, never applied: a newer
            // unknown entry holds the key and the local value stays as it
            // is (not cleared, not written out); an older one is replaced
            // by the local statement, a tombstone included.
            return l.t > c.t ? .push(l.t) : .none
        case (let l?, let c?):
            if l.value == c.value {
                return c.t > l.t ? .adoptStampOnly : .none
            }
            if c.t > l.t { return .adopt }
            if l.t > c.t { return .push(l.t) }
            // Equal stamps, different values. A held VALUE against a
            // tombstone with the very same event stamp is no real conflict:
            // a person's clear carries its own moment, so an equal stamp
            // only comes from a tombstone that was derived from the value's
            // stamp (an old install's loop) or stored beside it. The device
            // that holds the value writes it back, and the other side
            // adopts it instead of waiting forever. Stamp zero is
            // pre-family stock against a legacy statement and stays the
            // honest tie: writing it back would revive a decided removal.
            if l.value != nil, c.value == nil, l.t > 0 { return .push(l.t) }
            // Otherwise an honest tie. Keep local, write nothing. The next
            // real action on either side resolves it.
            return .none
        }
    }

    /// The speed of a book from the library, whose id has no namespace.
    static func isSpeedOfABook(_ key: String) -> Bool {
        let prefix = AppStorageKeys.playbackRatePrefix
        return key.hasPrefix(prefix) && ItemNamespace.of(String(key.dropFirst(prefix.count))) == nil
    }

    /// Builds the local entry for `decide` from what the stores know. A value
    /// without a stamp is pre-family stock → t = 0. No value and no stamp =
    /// never set → nil. No value WITH a stamp = local tombstone.
    static func localEntry(value: UserChoiceValue?, stamp: Double?) -> UserChoiceEntry? {
        if value == nil && stamp == nil { return nil }
        return UserChoiceEntry(value: value, t: stamp ?? 0)
    }

    /// Merged recent-searches list: live elements sorted by event time (newest
    /// first), pre-family ties (t = 0) keep their local order, capped. Cap
    /// eviction is NOT a tombstone. An evicted term simply falls off the end
    /// here; only explicit remove/clear travels as a tombstone. One term in
    /// two spellings is one search, as recording it keeps it: the newest
    /// statement about it decides, a removal of either spelling included.
    static func mergedSearches(elements: [(term: String, entry: UserChoiceEntry)],
                               localOrder: [String], cap: Int) -> [String] {
        let localIndex = Dictionary(uniqueKeysWithValues:
            localOrder.enumerated().map { ($1, $0) })
        var said: Set<String> = []
        return elements
            .sorted { a, b in
                if a.entry.t != b.entry.t { return a.entry.t > b.entry.t }
                if (a.entry.value == nil) != (b.entry.value == nil) { return b.entry.value == nil }
                let ia = localIndex[a.term] ?? Int.max
                let ib = localIndex[b.term] ?? Int.max
                if ia != ib { return ia < ib }
                return a.term < b.term
            }
            .filter { said.insert($0.term.lowercased()).inserted && $0.entry.value != nil }
            .map(\.term)
            .prefix(cap).map { $0 }
    }

    /// The last-heard statements of the blob as stations with their time,
    /// read by the station rule: a station with the statement's time, a
    /// tombstone gone. A statement this build cannot read (no entry, a kind
    /// it does not know, a value that is no station) says nothing: the
    /// station heard here stays with its own time, 0 when it has none; one
    /// never heard here cannot be shown. `unreadable` names them all.
    static func recentElements(statements: [(id: String, entry: UserChoiceEntry?)],
                               local: [RadioStation], localTimesMs: [String: Double])
        -> (elements: [(station: RadioStation, t: Double)], unreadable: [String]) {
        var elements: [(station: RadioStation, t: Double)] = []
        var unreadable: [String] = []
        for statement in statements {
            let read: StationStatement = statement.entry.map { $0.unknownKind ? .unreadable : StationStatement.read($0.value) } ?? .unreadable
            switch read {
            case .station(let station):
                elements.append((station, statement.entry?.t ?? 0))
            case .tombstone:
                continue
            case .unreadable:
                unreadable.append(statement.id)
                if let here = local.first(where: { $0.id == statement.id }) {
                    elements.append((here, localTimesMs[statement.id] ?? 0))
                }
            }
        }
        return (elements, unreadable)
    }

    /// The last-heard stations across the person's devices: every statement
    /// with a station, newest play first (tombstones drop out), capped like
    /// the local ring. Both devices compute the same list from the blob.
    /// A tie in time keeps the LOCAL order (a ring imported into the blob
    /// at once carries one stamp for every station), the id decides only
    /// between stations this device never held. Same shape as the searches.
    static func mergedRecents(elements: [(station: RadioStation, t: Double)],
                              localOrder: [String], cap: Int) -> [(station: RadioStation, t: Double)] {
        let localIndex = Dictionary(localOrder.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        var seen: Set<String> = []
        return elements
            .sorted { a, b in
                if a.t != b.t { return a.t > b.t }
                let ia = localIndex[a.station.id] ?? Int.max
                let ib = localIndex[b.station.id] ?? Int.max
                if ia != ib { return ia < ib }
                return a.station.id < b.station.id
            }
            .filter { seen.insert($0.station.id).inserted }
            .prefix(cap).map { $0 }
    }

    /// Favorites keep the LOCAL order; adopted stations append at the end,
    /// oldest adopted first. A reconcile must never reshuffle the row the
    /// person arranged by favoriting over time.
    static func favoritesAppending(local: [RadioStation],
                                   adopted: [(station: RadioStation, t: Double)]) -> [RadioStation] {
        let known = Set(local.map(\.id))
        let fresh = adopted
            .filter { !known.contains($0.station.id) }
            .sorted { a, b in a.t != b.t ? a.t < b.t : a.station.id < b.station.id }
            .map(\.station)
        return local + fresh
    }

    /// Keeps the newest `cap` statements of one dynamic family in the blob.
    /// Returns the keys to DROP. `statement` names what a key says: an old
    /// and a new key of one title (Navidrome's new ids) are ONE statement
    /// and cost one place, ranked by the newer of the two; counted raw, a
    /// moved stock filled the cap twice. Deterministic tie-break so two
    /// devices prune identically.
    static func overflowKeys(entries: [(key: String, t: Double)], cap: Int,
                             statement: (String) -> String = { $0 }) -> [String] {
        var newest: [String: Double] = [:]
        var keys: [String: [String]] = [:]
        for entry in entries {
            let said = statement(entry.key)
            newest[said] = max(newest[said] ?? -.greatestFiniteMagnitude, entry.t)
            keys[said, default: []].append(entry.key)
        }
        guard newest.count > cap else { return [] }
        let ranked: [(statement: String, t: Double)] = newest
            .map { (statement: $0.key, t: $0.value) }
            .sorted { a, b in a.t != b.t ? a.t > b.t : a.statement < b.statement }
        return ranked.dropFirst(cap).flatMap { (keys[$0.statement] ?? []).sorted() }
    }
}
