// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// What stands at counted places of the podcast code: the one door to an
    /// act, the one sentence, the form nobody writes any more. A place more
    /// or less is red.
    @Suite struct PodcastPlacesFenceTests {
        struct Places: Sendable {
            let form: Pattern
            /// A line that has the form: planted, the fence must see it.
            let sample: String
            let below: String
            let stock: [String: Int]

            init(_ form: String, sample: String, below: String = "Sources/", _ stock: [String: Int] = [:]) {
                self.form = Pattern(form)
                self.sample = sample
                self.below = below
                self.stock = stock
            }
        }

        static let places: [String: Places] = [
            // The server and its client.
            "no view calls the server's client": Places(
                #"apiClient ?\. ?(?!baseURL)\w+ ?\("#, sample: "try await session.apiClient\n    .fetchLibraryFolders(id)", below: "Sources/Views/"),
            "no view reads the server's address off the client": Places(
                #"apiClient ?\. ?baseURL"#, sample: "Text(session.apiClient\n    .baseURL.absoluteString)", below: "Sources/Views/"),
            "whether Pinchflat is set up has one answer": Places(
                #"serverURL != nil"#, sample: "if PinchflatClient.serverURL != nil {}"),
            "JSON is made through the one rule": Places(
                #"JSONSerialization\.data\(withJSONObject:"#, sample: "try JSONSerialization.data(withJSONObject: x)",
                ["Sources/Models/JSONBody.swift": 1]),
            "a Basic header is built once per client": Places(
                #""Basic "#, sample: "let header = \"Basic \" + token",
                ["Sources/Networking/GPodderClient.swift": 1, "Sources/Networking/PinchflatClient.swift": 1,
                 "Sources/Networking/PodcastFeedAuth.swift": 1, "Sources/Networking/ServerGate.swift": 1, "Sources/Networking/StationAccess.swift": 1]),

            // Imports.
            "both entrances of the import hang on the one modifier": Places(
                #"\.modifier\(ForeignImportEntries\("#, sample: ".modifier(ForeignImportEntries(onPick: pick))",
                ["Sources/Views/NextStepsView.swift": 1, "Sources/Views/PodcastSourceView.swift": 1]),
            "the import has one file picker": Places(
                #"\.fileImporter\("#, sample: ".fileImporter(isPresented: $x) { _ in }",
                ["Sources/Views/BookmarkMeasure.swift": 1, "Sources/Views/LocalFilesView.swift": 1,
                 "Sources/Views/Podcasts/ForeignImportSheet.swift": 1]),
            "preview and result say that no show is followed": Places(
                #"NoneFollowedLine\(feeds:"#, sample: "NoneFollowedLine(feeds: 3)", ["Sources/Views/Podcasts/ForeignImportSheet.swift": 2]),
            "the sentence that no show is followed stands once": Places(
                #"Text\("The file names"#, sample: "Text(\"The file names \\(count) shows\")", ["Sources/Views/Podcasts/ForeignImportSheet.swift": 1]),
            "a journey finds the sentence that no show is followed": Places(
                #""foreign-import-none-followed""#, sample: ".accessibilityIdentifier(\"foreign-import-none-followed\")",
                ["Sources/Views/Podcasts/ForeignImportSheet.swift": 1]),
            "the guide and the sheet say the one sentence about the Pocket Casts login": Places(
                #"\bpocketCastsPrivacyLine\b"#, sample: "Text(ImportGuide.pocketCastsPrivacyLine)",
                ["Sources/Models/ImportGuides.swift": 2, "Sources/Views/Podcasts/ForeignImportSheet.swift": 1]),

            // Whose shows are read, and by whom.
            "no view asks the RSS provider by name": Places(
                #"rssProvider\.(?:show\(forEpisodeId|showItems\()"#, sample: "rssProvider.showItems(id)", below: "Sources/Views/"),
            "nobody joins the followed shows by hand": Places(
                #"\.shows \+ ABSPodcastProvider\.shared\.shows"#, sample: "subs.shows\n    + ABSPodcastProvider.shared.shows"),
            "the sources are merged in one place": Places(
                #"\babsFeeds\b"#, sample: "let absFeeds = Set(x)", ["Sources/Models/PodcastShowMerge.swift": 2]),
            // The first asks the switch of the source before it; the second
            // is the seed of the recommendations, which the switch does not
            // empty: a hidden source is not a forgotten one.
            "the shows not archived have two readers": Places(
                #"(?<!var )\bactiveShows\b"#, sample: "provider.activeShows",
                ["Sources/Providers/PodcastRecommendationsStore.swift": 1, "Sources/ViewModels/PodcastShowSources.swift": 1]),
            "no surface speaks for the subscription store": Places(
                #"(?:\bsubs|PodcastSubscriptions\.shared)\.objectWillChange\.send\(\)"#, sample: "subs.objectWillChange.send()"),
            "the episode page reaches no subscription store": Places(
                #"PodcastSubscriptions\.shared"#, sample: "PodcastSubscriptions.shared",
                below: "Sources/Views/Podcasts/PodcastEpisodeDetailView.swift"),
            "every episode row is built here": Places(
                #"PodcastEpisodeRow\(item:"#, sample: "PodcastEpisodeRow(item: item)",
                ["Sources/Views/Podcasts/PodcastShowView.swift": 1, "Sources/Views/PodcastsView.swift": 2]),
            "every episode row gets its facts from the store its page observes": Places(
                #"facts: \.of\(item\.id, in: subs\)"#, sample: "facts: .of(item.id, in: subs)",
                ["Sources/Views/Podcasts/PodcastShowView.swift": 1, "Sources/Views/PodcastsView.swift": 2]),

            // Subscribing and unsubscribing.
            "who subscribes past the question whether the server holds the show": Places(
                #"(?<!func )\b(?:subscribe|follow)\(urlString:"#, sample: "await subs.subscribe(urlString: raw)",
                ["Sources/Providers/PodcastSubscriptions.swift": 6]),
            "who subscribes": Places(
                #"(?<!func )\bsubscribeUnlessOnServer\(urlString:"#, sample: "await subs.subscribeUnlessOnServer(urlString: raw)",
                ["Sources/Networking/GPodderSync.swift": 2, "Sources/Networking/PinchflatClient.swift": 1,
                 "Sources/Providers/PodcastSubscriptions.swift": 3, "Sources/Providers/SubscribeTap.swift": 1,
                 "Sources/Views/CatalogDetailExtras.swift": 1]),
            "a mechanism that subscribes says it is no tap": Places(
                #"isSingleUserAct: false"#, sample: "isSingleUserAct: false",
                ["Sources/Networking/GPodderSync.swift": 2, "Sources/Networking/PinchflatClient.swift": 1,
                 "Sources/Providers/PodcastSubscriptions.swift": 4]),
            "the notice of an empty feed has one host": Places(
                #"(?<!var )\bemptyFeedNotice\b"#, sample: "subs.emptyFeedNotice != nil",
                ["Sources/Providers/PodcastSubscriptions.swift": 1, "Sources/Views/Podcasts/PodcastSubscribeNoticeHost.swift": 4]),
            "the notice of an unread server has one host": Places(
                #"(?<!var )\bserverUnreadNotice\b"#, sample: "subs.serverUnreadNotice = true",
                ["Sources/Networking/GPodderSync.swift": 1, "Sources/Views/PodcastsView.swift": 1,
                 "Sources/Views/Podcasts/PodcastComponents.swift": 1,
                 "Sources/Views/Podcasts/PodcastSubscribeNoticeHost.swift": 3]),
            "nobody drops the server's answer to a subscription": Places(
                #"_ = await ABSPodcastProvider\.shared\.subscribeOnServer"#,
                sample: "_ = await ABSPodcastProvider.shared.subscribeOnServer(feedURL)"),
            "a heard show is forgotten in one place": Places(
                #"\.forgetListened\("#, sample: "store.forgetListened(feed)", ["Sources/Views/Podcasts/PodcastComponents.swift": 1]),
            // The one action of the person; what gpodder's server took away;
            // the store itself, which trades one address for another.
            "who takes a subscription from the store": Places(
                #"(?<!func )\bunsubscribe\(id:"#, sample: "subs.unsubscribe(id: id)",
                ["Sources/Networking/GPodderSync.swift": 2, "Sources/Providers/PodcastSubscriptions.swift": 3,
                 "Sources/Views/Podcasts/PodcastHelpers.swift": 1]),
            "who unsubscribes for the person": Places(
                #"(?<!func )\bpodcastUnsubscribe\("#, sample: "podcastUnsubscribe(show)",
                ["Sources/Views/PodcastSourceView.swift": 1, "Sources/Views/Podcasts/PodcastHelpers.swift": 1,
                 "Sources/Views/Podcasts/PodcastShowView.swift": 2, "Sources/Views/Podcasts/PremiumFeedsSection.swift": 1]),
            "who archives a show of the server": Places(
                #"\.setArchived\("#, sample: "provider.setArchived(id, true)",
                ["Sources/Providers/PodcastSubscriptionSync.swift": 1, "Sources/Views/PodcastSourceView.swift": 1,
                 "Sources/Views/Podcasts/PodcastHelpers.swift": 1]),
            "who starts a round of gpodder": Places(
                #"GPodderSync\.shared\.reconcile\("#, sample: "await GPodderSync.shared.reconcile()",
                ["Sources/Networking/PodcastRefreshService.swift": 1, "Sources/Views/GPodderSettingsView.swift": 1,
                 "Sources/Views/PodcastAccountBehaviour.swift": 1, "Sources/Views/Podcasts/PodcastComponents.swift": 1,
                 "Sources/Views/Podcasts/PodcastHelpers.swift": 1, "Sources/Views/PodcastsView.swift": 1]),

            // The hide of a tile may empty the list, the pass of the mirror
            // may not: a wrong list would take the last show for good.
            "who hides a mirrored show": Places(
                #"(?<!func )\bhideMirrored\("#, sample: "subs.hideMirrored(feedURL: feed)", ["Sources/Networking/PinchflatClient.swift": 1]),
            "who takes a show the mirror no longer lists": Places(
                #"(?<!func )\bremoveMirrored\("#, sample: "subs.removeMirrored(feedURL: feed)", ["Sources/Networking/PinchflatClient.swift": 1]),
            "the page of a catalog title shows why its feed was refused": Places(
                #"if let refusal = localFeed\.refusal \{"#, sample: "if let refusal = localFeed.refusal {}",
                ["Sources/Views/CatalogDetailExtras.swift": 1]),
            "the page of a catalog title shows that its feed is followed": Places(
                #"\blocalFeed\.subscribed\b"#, sample: ".disabled(localFeed.subscribed)", ["Sources/Views/CatalogDetailExtras.swift": 3]),
            // Declared once; without the call in the rest of an account that
            // was switched there would be no way out of it.
            "where gpodder's page offers to disconnect": Places(
                #"\bdisconnectButton\(\)"#, sample: "disconnectButton()", ["Sources/Views/GPodderSettingsView.swift": 3]),
            "where gpodder's page offers to go on with this account": Places(
                #"\bcontinueButton\(\)"#, sample: "continueButton()", ["Sources/Views/GPodderSettingsView.swift": 2]),
            "who disconnects gpodder": Places(
                #"GPodderSync\.shared\.disconnect\(\)"#, sample: "GPodderSync.shared.disconnect()", ["Sources/Views/GPodderSettingsView.swift": 1]),
            "a journey finds the way to disconnect": Places(
                #""gpodder-disconnect""#, sample: ".accessibilityIdentifier(\"gpodder-disconnect\")", ["Sources/Views/GPodderSettingsView.swift": 1]),

            // What travels to the other devices.
            "who hands a show to the system": Places(
                #"\bPodcastShowEntity\(id:"#, sample: "PodcastShowEntity(id: show.id, title: show.title)", ["Sources/AppShortcuts.swift": 2]),
            "the show of an offered episode takes the title of the offer": Places(
                #"title: offer\.showTitle\)"#, sample: "PodcastShow(id: id, title: offer.showTitle)", ["Sources/AppShortcuts.swift": 1]),
            "who asks for the switch of iCloud itself": Places(
                #"(?<!var )\bpodcastICloudSyncEnabled\b"#, sample: "guard AppStorageKeys.podcastICloudSyncEnabled else { return }",
                ["Sources/Models/AppStorageKeys.swift": 1, "Sources/Networking/CloudKitChoiceCarrier.swift": 1,
                 "Sources/Networking/CloudKitPlaylistCarrier.swift": 1, "Sources/Networking/CloudKitStandCarrier.swift": 1,
                 "Sources/Networking/CloudKitStatsCarrier.swift": 1, "Sources/Networking/ICloudWay.swift": 1]),
            "who asks whether anything travels": Places(
                #"(?<!var )\bsyncAcrossDevicesEnabled\b"#, sample: "guard AppStorageKeys.syncAcrossDevicesEnabled else { return }",
                ["Sources/Models/ListeningStats.swift": 4, "Sources/Networking/FeedAuthSync.swift": 1,
                 "Sources/Networking/MaerPlaylistCloudSync.swift": 1, "Sources/Networking/MaerSyncStandingReader.swift": 1,
                 "Sources/Networking/PlaybackClaimSync.swift": 4, "Sources/Networking/PodcastCloudSync.swift": 4,
                 "Sources/Networking/UserChoiceCloudSync.swift": 1, "Sources/Views/Radio/RadioView.swift": 1]),
            "where the key of the switch stands": Places(
                #"(?<!static let )\bpodcastICloudSync\b"#, sample: "@AppStorage(AppStorageKeys.podcastICloudSync) var on = true",
                ["Sources/Models/AppStorageKeys.swift": 2, "Sources/Models/UserChoiceSync.swift": 1,
                 "Sources/Views/MaerSyncSettingsView.swift": 1, "Sources/Views/SettingsView.swift": 4]),

            // The pages.
            "a feed address opens the one show page": Places(
                #"\bPodcastShowView\(feedURL:"#, sample: "PodcastShowView(feedURL: feed)",
                ["Sources/Views/Podcasts/PodcastNavigation.swift": 1]),
            "no second show page and no route to one": Places(
                #"\bshowPreview\b|\bPodcastShowPreviewView\b"#, sample: "case showPreview(feedURL: String)"),
            "the show page hands the row whether it downloads": Places(
                #"showsDownload: caps\.downloads"#, sample: "showsDownload: caps.downloads",
                ["Sources/Views/Podcasts/PodcastShowView.swift": 1]),
            "episode and show page open the settings by the one button": Places(
                #"\bPodcastShowSettingsButton \{"#, sample: "PodcastShowSettingsButton { shows = true }",
                ["Sources/Views/Podcasts/PodcastEpisodeDetailView.swift": 1, "Sources/Views/Podcasts/PodcastShowView.swift": 1]),
            "page and menu name the way into a folder alike": Places(
                #"Label\("Add to Folder", systemImage: "folder\.badge\.plus"\)"#,
                sample: "Label(\"Add to Folder\", systemImage: \"folder.badge.plus\")",
                ["Sources/Views/Podcasts/PodcastHelpers.swift": 1, "Sources/Views/Podcasts/PodcastShowView.swift": 1]),
            "a journey finds the way into a folder on page and menu": Places(
                #""add-to-folder""#, sample: ".accessibilityIdentifier(\"add-to-folder\")",
                ["Sources/Views/Podcasts/PodcastHelpers.swift": 1, "Sources/Views/Podcasts/PodcastShowView.swift": 1]),
            "the heading of the folders leads to their page": Places(
                #"destination: PodcastRoute\.folders\b"#, sample: "RowHeading.entry(\"Folders\", destination: PodcastRoute.folders)",
                ["Sources/Views/Podcasts/PodcastFolderViews.swift": 1]),
            "a folder's tile takes its side from the rule": Places(
                #"side: PodcastFolderRow\.side\(forWidth: rowWidth\)"#, sample: "side: PodcastFolderRow.side(forWidth: rowWidth)",
                ["Sources/Views/Podcasts/PodcastFolderViews.swift": 1]),
            "the show page opens with its choices read": Places(
                #"\.task\(id: preferencesSlot\) \{ readPreferences\(\) \}"#, sample: ".task(id: preferencesSlot) { readPreferences() }",
                ["Sources/Views/Podcasts/PodcastShowView.swift": 1]),
            "the settings of a show open with its values read": Places(
                #"\.onAppear \{ reloadFromStore\(\) \}"#, sample: ".onAppear { reloadFromStore() }",
                ["Sources/Views/Podcasts/PodcastShowSettingsSheet.swift": 1]),
            "the show page binds its choices under the one id": Places(
                #"PodcastShowPreferences\.binding\(path, of: \$preferences, showId: preferencesId, mode: mode\)"#,
                sample: "PodcastShowPreferences.binding(path, of: $preferences, showId: preferencesId, mode: mode)",
                ["Sources/Views/Podcasts/PodcastShowView.swift": 1]),
            "who binds the choices of a show": Places(
                #"\bPodcastShowPreferences\.binding\("#, sample: "PodcastShowPreferences.binding(path, of: $preferences, showId: show.id)",
                ["Sources/Views/Podcasts/PodcastShowSettingsSheet.swift": 2, "Sources/Views/Podcasts/PodcastShowView.swift": 1]),
            "the show page writes a choice in one place": Places(
                #"\.store\("#, sample: "preferences.store(path, showId: other)", below: "Sources/Views/Podcasts/PodcastShowView.swift",
                ["Sources/Views/Podcasts/PodcastShowView.swift": 1]),
            "the filter button writes its one choice under the one id": Places(
                #"preferences\.store\(\\\.unplayedOnly, showId: preferencesId, mode: mode\)"#,
                sample: "preferences.store(\\.unplayedOnly, showId: preferencesId, mode: mode)",
                ["Sources/Views/Podcasts/PodcastShowView.swift": 1]),
            "the settings show the values for all shows": Places(
                #"\bPodcastGeneralSection\(choices:"#, sample: "PodcastGeneralSection(choices: $choices)", ["Sources/Views/SettingsView.swift": 1]),
            "the sheet of a show draws both lists of its values": Places(
                #"ForEach\(Self\.(?:arrivals|downloads)\) \{ generalPicker\(\$0\) \}"#, sample: "ForEach(Self.arrivals) { generalPicker($0) }",
                ["Sources/Views/Podcasts/PodcastShowSettingsSheet.swift": 2]),
            "each value of a show has the way back to all shows": Places(
                #"Text\("As for all shows \(\\\(field\.label\(field\.general\)\)\)"\)\.tag\(String\?\.none\)"#,
                sample: "Text(\"As for all shows (\\(field.label(field.general)))\").tag(String?.none)",
                ["Sources/Views/Podcasts/PodcastShowSettingsSheet.swift": 1]),
            // A menu cuts "As for all shows (All)" to a few letters there.
            "at large text the values of podcasts stand as rows": Places(
                #"(?<!func )\bchoicesAsRowsWhenLarge\(\)"#, sample: ".choicesAsRowsWhenLarge()",
                ["Sources/Views/PlayedTailBookRow.swift": 1, "Sources/Views/Podcasts/PodcastGeneralSection.swift": 1,
                 "Sources/Views/Podcasts/PodcastShowSettingsSheet.swift": 1]),
            "the show page holds the similar shows": Places(
                #"\bSimilarShowsSection\(show:"#, sample: "SimilarShowsSection(show: shown)", ["Sources/Views/Podcasts/PodcastShowView.swift": 1]),
            "the similar shows are asked for when the section appears": Places(
                #"\.task\(id: show\.feedURL\)"#, sample: ".task(id: show.feedURL) {}", below: "Sources/Views/Podcasts/SimilarShowsSection.swift",
                ["Sources/Views/Podcasts/SimilarShowsSection.swift": 1]),
            "the similar shows stand in the one row": Places(
                #"\bSimilarShowsRow\(answer: answer\)"#, sample: "SimilarShowsRow(answer: answer)",
                ["Sources/Views/Podcasts/SimilarShowsSection.swift": 1]),
            "the card of an episode takes the one pair of lines": Places(
                #"\bPodcastCardLines\(title: item\.title, show: item\.media\?\.metadata\?\.authorName \?\? " ", room: titleMinHeight \+ 5 \+ showMinHeight\)"#,
                sample: "PodcastCardLines(title: item.title, show: item.media?.metadata?.authorName ?? \" \", room: titleMinHeight + 5 + showMinHeight)",
                ["Sources/Views/Podcasts/PodcastComponents.swift": 1]),
            "a cover asks what its finished load may write": Places(
                #"CoverLanding\.of\(answer, isCancelled: Task\.isCancelled, isAbsent: AbsentCovers\.contains\(url\)\)"#,
                sample: "CoverLanding.of(answer, isCancelled: Task.isCancelled, isAbsent: AbsentCovers.contains(url))",
                ["Sources/Views/CachedAsyncImage.swift": 1]),
            "folders are suggested into being by a tap only": Places(
                #"\bSmartFolders\.create\("#, sample: "SmartFolders.create(chosen)", ["Sources/Views/Podcasts/SmartFolderSheet.swift": 1]),
            "the suggestion of folders reaches no store and no network": Places(
                #"createFolder|\.set\(|refresh|fetch|URLSession|HTTP\."#, sample: "store.createFolder(name: name)",
                below: "Sources/Models/SmartFolderSuggestion.swift"),
            "the similar shows subscribe nothing": Places(
                #"\bsubscribe\w*\("#, sample: "subs.subscribe(show)", below: "Sources/Views/Podcasts/SimilarShowsSection.swift"),
            "who says the lower-case key of a chart genre": Places(
                #"appleCategory\(forGenreId:"#, sample: "PodcastCategoryMapping.appleCategory(forGenreId: 1301)",
                ["Sources/Models/PodcastCategoryMapping.swift": 1, "Sources/Providers/PodcastRecommendationsStore.swift": 1]),

            "the podcast tab shows the subscriptions in the chosen sort, unfiltered": Places(
                #"shows: shows, snapshot: snapshot, sort: subscriptionSort, filter: \.alle"#,
                sample: "shows: shows, snapshot: snapshot, sort: subscriptionSort, filter: .alle", ["Sources/Views/PodcastsView.swift": 1]),
            "the shows of the podcast tab stand under one heading": Places(
                #"RowHeading\(title: "Subscriptions""#, sample: "RowHeading(title: \"Subscriptions\",", ["Sources/Views/PodcastsView.swift": 1]),
            "a tile says that its show comes from the mirror": Places(
                #"if info\.show\.origin != nil \{ PinchflatGlyph\(\) \}"#, sample: "if info.show.origin != nil { PinchflatGlyph() }",
                ["Sources/Views/Podcasts/PodcastComponents.swift": 1]),
            "which views take the snapshot of the shows": Places(
                #"PodcastSections\.snapshot\("#, sample: "PodcastSections.snapshot(shows: shows)", below: "Sources/Views/",
                ["Sources/Views/HomeView.swift": 1, "Sources/Views/Podcasts/PodcastFolderViews.swift": 2, "Sources/Views/PodcastsView.swift": 4]),

            // What a drawing does not do.
            "the podcast tab makes the key of a show once": Places(
                #"PodcastIdentity\.feedKey\(|normalizeFeedURL\(|allShows\.(?:isEmpty|filter)"#, sample: "allShows.filter { $0.isPaid }",
                below: "Sources/Views/PodcastsView.swift", ["Sources/Views/PodcastsView.swift": 1]),
            "who gathers the shows heard": Places(
                #"CoListenedShows\.current\(\)"#, sample: "CoListenedShows.current()",
                ["Sources/Providers/PodcastRecommendationsStore.swift": 1, "Sources/Views/HomeView.swift": 1, "Sources/Views/PodcastsView.swift": 2]),
            "who asks for the mirrored episodes": Places(
                #"(?<!func )\bmirroredEpisodeGuids\(\)"#, sample: "subs.mirroredEpisodeGuids()", ["Sources/Views/PodcastsView.swift": 2]),
            "who makes the keys of the followed feeds": Places(
                #"(?<!func )\bownedFeedKeys\("#, sample: "PodcastShowSources.ownedFeedKeys()",
                ["Sources/Providers/CoListenedShows.swift": 1, "Sources/ViewModels/PodcastShowSources.swift": 1,
                 "Sources/ViewModels/SharedRows.swift": 1]),
            "the shuffle asks how many pages there are": Places(
                #"Self\.pageCount\(total:"#, sample: "Self.pageCount(total: total, size: size)", ["Sources/Providers/CatalogShuffle.swift": 1]),
            "nobody rounds the pages of the shuffle up by hand": Places(
                #"\+ gutenbergPageSize - 1"#, sample: "(total + gutenbergPageSize - 1) / gutenbergPageSize"),

            // The names of a feed.
            "the identifiers of a feed are declared once": Places(
                #"static (?:func|let|var) (?:addressLine|stableHash|feedHost|maskedFeedURL|normalizeFeedURL|collapseKey|collapseInto|originalGuid|twinEpisodeId|carryStoreFacts|isTokenFeedURL|secretQueryParams)\b"#,
                sample: "static let stableHash = PodcastIdentity.stableHash",
                ["Sources/Models/PodcastFeedAddress.swift": 2, "Sources/Models/PodcastIdentity.swift": 10]),
            "the subscriptions declare no identifier of a feed": Places(
                #"static (?:func|let|var) (?:feedKey|showTitle|migrate|merge)\b"#, sample: "static var feedKey: String { \"\" }",
                below: "Sources/Providers/PodcastSubscriptions.swift"),
        ]

        @Test("a counted place of the podcast code is neither more nor less", arguments: Self.places.keys.sorted())
        func theCountedPlaces(_ name: String) throws {
            let places = try #require(Self.places[name])
            let files = try Tree.shared.sources().filter { $0.path.hasPrefix(places.below) }
            // The planted line stands in a file of the fence's own ground;
            // each counted file without its places is an offender too.
            let planted = places.below.hasSuffix(".swift") ? places.below : places.below + "Planted.swift"
            let ground = files.first { $0.path == planted } ?? .planted("", at: planted)
            var offenders = places.stock.keys.sorted().map { TreeFile(path: $0, text: "") }
            offenders.append(ground.appending("\n" + places.sample))
            Fence.stock(files, keyed: places.stock, offenders: offenders) { [$0.path: places.form.count(in: $0.squeezed)] }
        }

        /// What a page does when another device's choices arrive: it reads.
        /// A write there would say the adopted value as a choice of this
        /// device, with this moment; without a reading the page of a show and
        /// its settings would show the value from before until they are
        /// opened again.
        @Test("a page that hears adopted choices reads them and writes nothing")
        func adoptingChoicesWritesNothing() throws {
            let head = "publisher(for: .userChoicesAdopted)) {"
            let writes = ["store(", "save(", ".set(", "setPodcast", "noteChoice", "noteScalar", "removeObject"]
            let reads = ["PodcastShowPreferences.load(", "reloadFromStore()", "readPreferences()"]
            let page = try Tree.shared.file("Sources/Views/Podcasts/PodcastShowView.swift")
            let sheet = try Tree.shared.file("Sources/Views/Podcasts/PodcastShowSettingsSheet.swift")
            // The sheet's file holds the entry of the episode page too.
            let listening = [page.path: 1, sheet.path: 2]
            func faults(_ file: TreeFile) -> [String] {
                var bodies: [String] = []
                var rest = file.code[...]
                while let at = rest.range(of: head) {
                    bodies.append(TreeFile(path: file.path, text: String(rest[at.lowerBound...])).declaration(head) ?? "")
                    rest = rest[at.upperBound...]
                }
                var found: [String] = []
                if let handlers = listening[file.path] {
                    if bodies.count != handlers { found.append("\(bodies.count) handlers instead of \(handlers)") }
                    found += bodies.filter { body in !reads.contains { body.contains($0) } }.map { _ in "a handler that reads nothing" }
                }
                guard !bodies.isEmpty else { return found }
                // The reading the handlers of the show's page and sheet share.
                bodies += ["func readPreferences(", "func reloadFromStore("].compactMap { file.declaration($0) }
                return found + bodies.flatMap { body in
                    (body.isEmpty ? ["a handler that was not read"] : []) + writes.filter { body.contains($0) }.map { "writes with \($0)" }
                }
            }
            let inHandler = ".onReceive(NotificationCenter.default.\(head) _ in preferences.store(\\.sort, showId: id) }"
            let inReading = ".onReceive(NotificationCenter.default.\(head) _ in reloadFromStore() }\nfunc reloadFromStore() { UserDefaults.standard.set(1, forKey: k) }"
            try Fence.eachFile(Tree.shared.files(in: ["Sources/Views"]), offenders: [
                .planted(inHandler), .planted(inReading),
                page.replacing("else { return }\n            readPreferences()\n", with: "else { return }\n"),
                sheet.replacing("else { return }\n                reloadFromStore()\n", with: "else { return }\n"),
                page.replacing(head, with: "publisher(for: .somethingElse)) {"),
            ], rule: faults)
            #expect(faults(.planted(".onReceive(NotificationCenter.default.\(head) _ in read() }\nfunc write() { x.set(1) }")).isEmpty)
        }

        /// A row is handed what it shows. With the store in it, every change
        /// of a subscription would draw every row again.
        @Test("the row of an episode reaches no subscription store, and who hands it facts observes theirs")
        func theEpisodeRowReachesNoStore() throws {
            let head = "struct PodcastEpisodeRow: View {"
            let rows = try Tree.shared.file("Sources/Views/Podcasts/PodcastComponents.swift")
            Fence.eachFile([rows], offenders: [
                rows.replacing(head, with: head + "\n    let subs = PodcastSubscriptions.shared"),
                rows.replacing(head, with: "struct AnotherRow: View {"),
            ]) { file in
                guard let row = file.declaration(head) else { return ["no row of an episode"] }
                return row.contains("PodcastSubscriptions") ? ["the row reaches the store"] : []
            }
            let observed = "@ObservedObject private var subs = PodcastSubscriptions.shared"
            let page = try Tree.shared.file("Sources/Views/Podcasts/PodcastShowView.swift")
            Fence.eachFile(try Tree.shared.files(in: ["Sources/Views"]), offenders: [
                page.replacing(observed, with: "private let subs = PodcastSubscriptions.shared"),
            ]) { file in
                file.code.contains("facts: .of(item.id, in: subs)") && !file.code.contains(observed) ? ["facts from a store it does not observe"] : []
            }
        }

        /// The downloads move the shared token and nothing a task of its own
        /// is keyed by, so a page would keep the old answer.
        @Test("a podcast page that takes the snapshot recomputes with the shared token")
        func theSnapshotHangsOnTheToken() throws {
            // What a snapshot stands in: the nearest modifier or function
            // above it. The tab's task waits for its sections in a function.
            let stands = Pattern(#"^\s*(?:\.(?:task|on)|(?:private |static )*func |(?:private )?var )"#)
            let allowed = [".taskOnPodcastChange", "func computeSections()"]
            func faults(_ file: TreeFile) -> [String] {
                file.lines.indices.compactMap { index in
                    guard file.lines[index].contains("PodcastSections.snapshot(") else { return nil }
                    let above = file.lines[...index].last { stands.isFound(in: $0) } ?? ""
                    return allowed.contains { above.contains($0) } ? nil
                        : "line \(index + 1): the snapshot is taken in \(above.trimmingCharacters(in: .whitespaces))"
                }
            }
            let tab = try Tree.shared.file("Sources/Views/PodcastsView.swift")
            Fence.eachFile(try Tree.shared.files(in: ["Sources/Views/Podcasts"]) + [tab], offenders: [
                .planted(".task(id: sort) {\n    let shows = allShows\n    let snapshot = PodcastSections.snapshot(shows: shows)\n}"),
                .planted(".task {\n    let snapshot = PodcastSections.snapshot(shows: shows)\n}"),
                .planted(".onAppear {\n    let snapshot = PodcastSections.snapshot(shows: shows)\n}"),
            ], rule: faults)
            #expect(faults(.planted(".taskOnPodcastChange {\n    let snapshot = PodcastSections.snapshot(shows: shows)\n}")).isEmpty)
        }

        /// A journey on request costs minutes; the small suite runs before
        /// every large build.
        @Test("no journey stands in the small suite and among the ones on request")
        func aJourneyStandsInOneSuite() throws {
            let small = "MaerUITests/MaerUITests.swift", onRequest = "MaerUITests/OnRequestJourneys.swift"
            let files = try Tree.shared.files([small, onRequest])
            let twin = "func testForeignImportFromTheNextSteps() {}"
            try Fence.wholeSet(files, offenders: [files.at(small).appending(twin), .planted("", at: onRequest)]) { files in
                let names = Pattern(#"func (test\w+)\("#)
                let asked = try Set(names.matches(in: files.at(onRequest).code).map { $0[1] })
                let inSmall = try names.matches(in: files.at(small).code).map { $0[1] }
                return (asked.contains("testForeignImportFromTheNextSteps") ? [] : ["the way through Next Steps is gone"])
                    + inSmall.filter(asked.contains).map { "\($0) stands in both suites" }
            }
        }
    }
}

extension TextGate {
    /// Rows of the inventory a person looks a part up by.
    @Suite struct PodcastInventoryFenceTests {
        @Test("the inventory names the sync beside the exclusivity and the menu beside the folders")
        func theRowsNameTheirWays() throws {
            let rows: [(named: String, holds: [String])] = [
                ("`PodcastServerExclusivity`", ["`PodcastServerExclusivity.afterSync`", "reist nach dem Ende der Uebernahme"]),
                ("| **Ordner fuer Podcast-Abos**", ["`PodcastFolder.fileable`", "Kontextmenue eines Abos (`podcastShowMenu`"]),
            ]
            let inventory = try Tree.shared.file("docs/components.md")
            Fence.eachFile([inventory], offenders: rows.flatMap(\.holds).map { inventory.replacing($0, with: "") }) { file in
                rows.flatMap { row -> [String] in
                    guard let line = file.lines.first(where: { $0.contains(row.named) }) else { return ["no row \(row.named)"] }
                    return row.holds.filter { !line.contains($0) }.map { "\(row.named) does not name \($0)" }
                }
            }
        }
    }
}
