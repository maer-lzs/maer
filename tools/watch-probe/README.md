# Mär Messung (watch probe)

A small watch-only app for TestFlight that measures, on a real Apple Watch, what Mär on the watch would rely on. It is a project of its own with its own bundle id (`fm.maer.probe`) and never part of Mär's build; `WatchProbeApartTests` keeps Mär's project free of any watch target.

## What it checks
1. Server, watch alone: `<address>/ping` over `URLSession`, with time and the path the request took.
2. Server, with iPhone: the same request while the phone is near.
3. Radio stream: a public stream through `AVPlayer` with the long-form audio session.
4. RSS episode: the first enclosure of a public feed, played the same way.

The address of the own server is typed on the watch; no account and no password are needed. Stream and feed can be changed on the watch.

## For the tester
1. Install the TestFlight build and open Mär Messung on the watch.
2. Enter the server address as in Mär on the iPhone.
3. iPhone in flight mode, watch on wifi: check 1, 3 and 4.
4. Watch only with the iPhone (watch wifi off): check 2, 3 and 4.
5. With the watch's own cellular, if it has one: check 1, 3 and 4.
6. After each, tap Share result and send the text.

## Building
The project has the form of Xcode's "Watch-only App" template: the target `WatchProbe` is the iOS container without code (`fm.maer.probe`, the entry in App Store Connect, "Mär Messung"), and it carries the target `WatchProbe Watch App` (`fm.maer.probe.watchkitapp`, `WKWatchOnly`) in its `Watch` folder. Only an archive of that container is an iOS archive the Organizer offers App Store Connect for; the watch app alone gave only release testing, enterprise and debugging. Its icon is `AppIcon` in `WatchProbe/Assets.xcassets`, Mär's icon at 1024 points. Uploading needs signing with the team the project names. `xcodebuild archive -project WatchProbe.xcodeproj -scheme WatchProbe -configuration Release -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO` builds the archive without signing and without an upload.
