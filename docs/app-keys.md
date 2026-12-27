# App-Schlüssel & Bau-Hygiene

**Politik:** Schlüsselwerte (Jamendo `client_id`, PodcastIndex Key+Secret) liegen
NIE im Repo — im offenen Code stehen nur leere Platzhalter. Die injizierten
Schlüssel authentifizieren die **App** gegenüber dem Dienst und tragen keine
Nutzerkennung. Ein vom Nutzer eingetragener eigener Schlüssel schlägt den
injizierten immer (`AppStorageKeys.resolvedAppKey`, eine Regel für beide Dienste);
ohne beide verhält sich die App wie bisher (Reihe entfällt still bzw. iTunes-Fallback).

**Bau-Ort:** `Config/AppKeys.local.xcconfig` (gitignored) mit
`MAER_JAMENDO_CLIENT_ID` / `MAER_PODCASTINDEX_KEY` / `MAER_PODCASTINDEX_SECRET`.
`Config/App.xcconfig` (Basis des App-Targets) bindet die committete
`Config/AppKeys.xcconfig` ein; diese hält leere Defaults und bindet die lokale
Datei ein, wenn sie da ist. `Maer-Info.plist`
substituiert die Werte in die InfoDictionary-Schlüssel `JamendoClientId` /
`PodcastIndexKey` / `PodcastIndexSecret`. Alle liegen
außerhalb des eingesammelten Ordners `Sources`; die lokale Datei darf nicht ins
Bundle kopiert werden. Ein Archiv bricht ab, wenn einer der drei Werte leer ist
(`scripts/release-keys.sh`).

# Bundle-Hygiene: was ausgeliefert wird

Die synchronisierte Gruppe des App-Targets trägt `path = Sources`. Doku,
Screenshots, Test-Korpora, Werkzeug-Konfiguration und die Projektdatei liegen
außerhalb und kommen nicht ins Bundle. Was die App aus der Wurzel braucht, ist
einzeln verankert: `Assets.xcassets`, `LICENSE` und `LICENSE-ADDITIONAL-TERMS`
(bewusst mitgeliefert, GPL-3.0) in der Ressourcen-Phase; `Maer-Info.plist` und
`Maer.entitlements` hängen an Bau-Einstellungen. Die Widget-Quellen unter
`LiveActivityWidget/` haben eine eigene synchronisierte Gruppe.

Zwei Eigenheiten, gemessen: **Verzeichniseinträge in `membershipExceptions` wirken
nicht** (Xcode entfernt sie sogar selbst wieder aus der Projektdatei), und `*`
überspringt in den Mustern kein `/`.

Wachhund: `ProjectFenceTests` in `tools/fences` prüft in jeder Beleg-Kette,
dass die Projektdatei keine Selbstreferenz trägt (Xcode injiziert sie automatisch,
sobald das Projekt offen ist und sich der Baum darunter ändert) und dass die
Schlüsseldatei nie Bundle-Mitglied wird.
