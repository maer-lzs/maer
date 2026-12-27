# Widget-Extension

Das Widget-Extension-Target (`MaerWidgetsExtension`) ist **bereits im
Xcode-Projekt enthalten** — beim Klonen ist nichts weiter einzurichten.
Die Swift-Dateien in diesem Ordner gehören nur zum Widget-Target.
`Sources/Models/WidgetShared.swift` (gemeinsamer Vertrag: Snapshot + Cover im
App-Group-Container) und sechs weitere Dateien aus `Sources` gehören App und
Widget; die Liste steht in der Projektdatei.

Nach einem Fork: dem Widget-Target unter Signing eine eigene Bundle-ID als Kind
der App-ID geben (z. B. `de.deinname.maer.widgets`) und die App-Gruppe an drei
Stellen anpassen (`Maer.entitlements`, `MaerWidgets.entitlements`,
`WidgetShared.swift`).
