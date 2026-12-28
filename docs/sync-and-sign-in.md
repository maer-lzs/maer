# Mär: sync and sign-in

Back to the [README](../README.md) · [Deutsch](sync-and-sign-in.de.md)

## Core sync rule

This is the heart of the app. A user-triggered seek action (scrubber, chapter jump, skip buttons, or lock screen control) is treated as intentional and synced immediately, even backwards. A warning dialog only appears if progress drops by more than 120 seconds **without user action**, for example due to a faulty client reset. If the user cancels, playback jumps back to the last stored position. The lock screen has no palm detection, so a series of more than five skips within four seconds there is not carried out further: the app asks once whether the whole series was meant.

When switching devices, the app checks the server before each playback start and waits up to 1.5 seconds for its answer; a server that does not answer in time does not hold the player, and the start goes ahead from the position on the device. A chapter or song you tap in a paused title begins at its place at once, and the server is asked beside it: only a position written after the tap moves the title. The entry with the newer timestamp wins: if another device wrote last, its position is adopted, even if it is **further back** (e.g. after deliberately rewinding there). On older servers without a timestamp, only a further-ahead server position is adopted. True simultaneous listening on two devices is not covered; in that case, the last writer wins.

When you start on a second device, the first one pauses by itself, as long as both sync over iCloud or a Mär sync service.

Where your server keeps your position, a title begins there, even when another person on the same Mär Sync account hears the same one. What you heard on in the web player of Audiobookshelf counts more than an older report from another of your devices.

If iCloud or Mär Sync brings the news of a further place while the title already plays, it goes on and the further place is kept: the title begins there the next time. Beyond two minutes Mär asks once whether to continue there.

Every progress write sends the current time and the finished status together, and the duration and progress whenever the duration is known, rather than a partial update; a partial update leaves the server to guess what to do with the fields it wasn't given, which previously caused real progress loss when only the finished flag was toggled. Without a known duration (a multi-file book the server gave none for) the app leaves duration and progress out, because a progress of 0 would overwrite the server's.

## Sign-in options

The app signs in either with your Audiobookshelf **username and password** (the default: it exchanges them for a token via `/login` and stores only the server's tokens in the keychain) or directly with an **API token**. The password sign-in asks the server for its tokens in the answer and runs in a session of its own, so no cookie of the sign-in stays in the app.

When the server offers **single sign-on** (OpenID Connect, set up in Audiobookshelf), the sign-in form shows a button for it under Connect. It opens your provider's page in the system's sign-in window and returns to Mär with the server's token; the server must admit Mär's own return address `maer://oauth`: its administrator adds it to the allowed redirect URIs in the server's OpenID settings.

Note for servers on the new JWT authentication (v2.26.0+): the password login and single sign-on can receive a short-lived access token there (from 3.0 on always), and with it a second token that renews it. The app renews the access by itself, also while a book plays. When the server cannot be reached, the app keeps you signed in and asks again later; only when the server refuses the renewal does the app offer a new sign-in, prefilled, and it deletes nothing on its own. An API key needs no renewal.

If your server redirects to another name, enter that name; Mär tells you which. Until then, songs from Navidrome and other Subsonic servers do not play when the redirect would take your sign-in along to the other name.

How to find your token:

- **Older server versions:** Web interface → Settings → Users → select your account → the token is displayed.
- **Newer server versions:** Web interface → Settings → API Keys → create a new key.

If you are not sure which variant your server uses, try both. One of these paths will exist.
