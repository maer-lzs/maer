# Mär: endpoints

Back to the [README](../README.md) · [Deutsch](endpoints.de.md)

## Endpoints

Audiobookshelf endpoints used (complete, measured on `Sources/Networking/APIClient.swift`):

| Purpose | Endpoint |
|---|---|
| Libraries, one library | `GET /api/libraries`, `GET /api/libraries/{id}` |
| Book list (progressive paging) | `GET /api/libraries/{id}/items?minified=1&limit=&page=` |
| Continue / Recently-Added shelves | `GET /api/libraries/{id}/personalized` |
| Book details, chapters and progress | `GET /api/items/{id}?expanded=1` |
| Write progress (book, podcast episode) | `PATCH /api/me/progress/{itemId}`, `PATCH /api/me/progress/{itemId}/{episodeId}` |
| One episode's progress | `GET /api/me/progress/{itemId}/{episodeId}` |
| Progress for the whole library | `GET /api/me` |
| Password sign-in | `POST /login` with `x-return-tokens: true` |
| Renew an access that expires | `POST /auth/refresh` with `x-refresh-token` |
| Sign-in methods the server offers | `GET /status` |
| Single sign-on (OpenID Connect, with PKCE) | `GET /auth/openid?…&redirect_uri=maer://oauth` in the system's sign-in window, then `GET /auth/openid/callback?state=&code=&code_verifier=` |
| Search (books/authors/series) | `GET /api/libraries/{id}/search?q=` |
| Bookmarks | `GET /api/me`, `POST /api/me/item/{id}/bookmark`, `DELETE /api/me/item/{id}/bookmark/{time}` |
| Cover, author image | `GET /api/items/{id}/cover?width=400` (grids, rows, CarPlay, widget), `GET /api/items/{id}/cover?raw=1` (book page, full player, lock screen), `GET /api/authors/{id}/image`; without a token, which follows once in the `Authorization` header after 401 or 403 |
| Podcast libraries (opt-in source) | `POST /api/podcasts`, `POST /api/podcasts/feed`, `POST /api/podcasts/{id}/download-episodes` |
| A show's cover, removing a show (needs delete rights) | `POST /api/items/{id}/cover`, `DELETE /api/items/{id}` |
| Upload of a local file to the server | `POST /api/upload` |
| Audio stream | direct `contentUrl` from the track data; the end of its redirects is asked once with `Range: bytes=0-0`, and the `Authorization: Bearer` header goes only to an end on the server itself |

gpodder/mygpo endpoints used (complete, `GPodderClient.swift`): `POST /api/2/auth/{user}/login.json`, `POST /api/2/devices/{user}/{device}.json` (the device registration stricter servers require), `GET/POST /api/2/subscriptions/{user}/{device}.json`, `GET/POST /api/2/episodes/{user}.json`.

A Nextcloud with the app GPodder Sync is reached under `index.php/apps/gpoddersync/`, its sign-in in the browser under `POST index.php/login/v2`, and an access Mär got there goes back with `DELETE ocs/v2.php/core/apppassword`.

The open catalogs and picture services (LibriVox, Project Gutenberg, the Internet Archive, Jamendo, Wikimedia Commons, Wikidata, MusicBrainz) stand with their hosts in `Sources/Models/ExternalSources.swift`.

Podcasts additionally talk to external **RSS feeds**, the **PodcastIndex** API and **iTunes** charts (discovery/metadata, optional key), your self-hosted **gpodder/mygpo** server, and a **Pinchflat** instance's `/sources/opml` for its channel list.

Music talks to your **Subsonic/OpenSubsonic** server (complete, `SubsonicClient.swift`: `ping`, `getOpenSubsonicExtensions`, `getMusicFolders`, `getAlbumList2`, `getAlbum`, `getAlbumInfo2`, `getArtists`, `getArtist`, `getArtistInfo2`, `getTopSongs`, `getSong`, `getRandomSongs`, `getGenres`, `getSongsByGenre`, `getStarred2`, `search3`, `getPlaylists`, `getPlaylist`, `createPlaylist`, `updatePlaylist`, `deletePlaylist`, `getBookmarks`, `createBookmark`, `deleteBookmark`, `getLyricsBySongId`, `getScanStatus`, `stream`, `getCoverArt`, `scrobble`, `star`, `unstar`), or your **Jellyfin** server (complete, `JellyfinClient.swift`: `Users/AuthenticateByName`, `QuickConnect/Enabled`, `QuickConnect/Initiate`, `QuickConnect/Connect`, `Users/AuthenticateWithQuickConnect`, `Users/Me`, `Users/{id}/Views`, `Users/{id}/Items`, `Users/{id}/Items/{id}`, `Users/{id}/FavoriteItems/{id}`, `Users/{id}/PlayedItems/{id}`, `UserItems/{id}/UserData`, `Items/{id}/Images/Primary`, `Artists`, `MusicGenres`, `Audio/{id}/universal`, `Audio/{id}/Lyrics`, `Playlists`, `Playlists/{id}`, `Playlists/{id}/Items`, `Items/{id}`), the **Cover Art Archive** (high-resolution covers via MusicBrainz ID), and **LRCLIB** (open lyrics fallback).

A Mär sync service, when set up, is reached over `GET /v2/key` (the service's key), `POST /v1/session`, or `POST /v2/session` where the service carries it (the sealed session the other requests travel in), `GET /v1/health`, `GET /v1/salt`, `POST /v1/password`, `POST /v1/token`, `GET`/`PUT /v1/doc/{kind}`, `GET /v1/docs/{kind}`, `GET /v1/katalog/{source}` where the service carries it, and the changes socket `/v1/changes`, all described in the service's own repository, [maer-sync](https://github.com/maer-lzs/maer-sync), whose README is a setup guide. **The wire itself is written down on both sides**: `docs/maer-sync-contract.md` here and `CONTRACT.md` there hold the same contract; the version line and its additions name the state, and each repository holds a fence against its own code.

Radio uses the open **[Radio Browser](https://www.radio-browser.info/)** catalog (`/json/stations/…`, `/json/states/…`, `/json/countries/`; `de1` first, then `all`) and plays your own stream URLs directly; the live song comes from the stream's own ICY metadata.
