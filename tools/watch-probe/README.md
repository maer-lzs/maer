# Mär Messung (watch probe)

A small watch-only app for TestFlight that measures, on a real Apple Watch, what Mär on the watch would rely on. It is a project of its own with its own bundle id (`fm.maer.probe`) and never part of Mär's build; `ProjectFenceTests` in `tools/fences` keeps Mär's project free of any watch target.

## What it checks
Every check starts with the line of the path monitor (`monitor satisfied, wifi` or `monitor unsatisfied, none`). watchOS keeps that monitor unsatisfied for an app that is not streaming audio, so the line is a reading only while a stream plays.

1. Server, watch alone: `<address>/ping` over `URLSession`, once without an audio session and once while a long-form stream plays (with the monitor line of that moment). Each answer gives the time and the path of the request: the kind of its local address (never the address), proxy, cellular, constrained, expensive and the protocol. A failure gives its code and the reason the network is unavailable, when the system gives one.
2. Server, with iPhone: the same check while the phone is near.
3. Radio stream: a public stream through `AVPlayer` with the long-form audio session.
4. RSS episode: the first enclosure of a public feed, played the same way.

The address of the own server is typed on the watch; no account and no password are needed. Stream and feed can be changed on the watch.

## For the tester
1. Install the TestFlight build and open Mär Messung on the watch.
2. Enter the server address as in Mär on the iPhone.
3. Watch alone: on the iPhone turn off both Wi-Fi and Bluetooth in the Settings app, not in Control Center. Flight mode alone keeps Bluetooth on, and the watch then still goes through the phone. Watch on a known Wi-Fi: check 1, 3 and 4.
4. The same with Bluetooth on the iPhone on and its Wi-Fi off: check 1.
5. Watch with the iPhone near and online: check 2, 3 and 4.
6. With the watch's own cellular, if it has one: check 1, 3 and 4.
7. After each, tap Share result and send the text.

## Building
The project has the form of Xcode's "Watch-only App" template: the target `WatchProbe` is the iOS container without code (`fm.maer.probe`, the entry in App Store Connect, "Mär Messung"), and it carries the target `WatchProbe Watch App` (`fm.maer.probe.watchkitapp`, `WKWatchOnly`) in its `Watch` folder. Only an archive of that container is an iOS archive the Organizer offers App Store Connect for; the watch app alone gave only release testing, enterprise and debugging. Its icon is `AppIcon` in `WatchProbe/Assets.xcassets`, Mär's icon at 1024 points. Uploading needs signing with the team the project names. `xcodebuild archive -project WatchProbe.xcodeproj -scheme WatchProbe -configuration Release -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO` builds the archive without signing and without an upload.

The rule that turns the metrics into a line, `PathReading`, is plain Swift. The target `WatchProbeTests` compiles that one file of the watch app into an iOS test bundle, so its tests run on an iOS simulator without a watchOS runtime: `xcodebuild test -project WatchProbe.xcodeproj -scheme WatchProbeTests -destination 'platform=iOS Simulator,name=<simulator>'`.
