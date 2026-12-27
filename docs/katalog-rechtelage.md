# Was wir je Katalog-Quelle über die Rechtelage WISSEN

Grundlage für jede Rechte-Angabe in der App. Regel: **Was hier nicht belegt ist, wird in
der App nicht behauptet.** Eine Angabe ist eine Aussage über fremde Rechte — sie darf nur
stehen, wo eine Quelle sie trägt.

**Wo die App etwas sagt (seit 25.10.2026):**
- **Keine Kachel trägt eine Rechte-Kapsel**, auf keiner Fläche, auch nicht bei Netlabels
  oder den Hörspielen mit CC-Lizenz.
- **Der Hinweis des Internet Archive** steht einmal oben auf jeder archive.org-Fläche
  (Hörbücher, Old Time Radio, Netlabels, Alte Schallplatten) und bei der Quelle in den
  Einstellungen, eine Stelle (`FreeCatalog.archiveRightsNotice`): „Diese Aufnahmen stammen
  aus dem Internet Archive. Ihre Rechtelage garantiert das Archiv nicht.“
- **Die Detailseite eines Titels** nennt seine Angabe; ein Siegel nur bei einer Aussage
  der Quelle, nie bei „Rechtelage nicht angegeben“.
- **„frei“ ist keine Rechtsaussage der App:** die Bereiche heißen „Offene Kataloge“ und
  „Aus offenen Katalogen“, die Jamendo-Reihe „Musik (Jamendo)“.

Angelegt am 05.08.2026: Der Fallback der Detail-Kapsel behauptete
„Public Domain" für **jeden** Titel ohne Lizenzfeld. Für die Klassik-Reihe traf das alle
**4.271** Titel. Nach der Nachschärfung (Schutzfristen sind ortsabhängig) lautet
die genaue Lage: für **408** Titel ist „gemeinfrei" in allen drei Rechtsräumen haltbar,
für **1.021** hängt die Antwort vom Ort des Hörers ab, und für **2.842** wissen wir
mangels Jahresangabe nirgends etwas. Die frühere Rahmung „782 nach US-Recht falsch" ist
aus US-Sicht richtig, greift aber zu kurz: Genau diese Titel sind in der Schweiz und in
der EU frei.

| Quelle | Namensraum | Was die Quelle liefert | Was die Detailseite sagt |
|---|---|---|---|
| **LibriVox** | `lv:` | Projekt-Prinzip: Aufnahmen sind gemeinfrei in den USA, „but not necessarily in other countries“ (LibriVox selbst) | „Gemeinfrei“, belegt |
| **Project Gutenberg** | `gut:` | Die Pruefung vom 05.08. galt den TEXTEN (Permissions-Seite: gemeinfrei in den USA). Fuer Hoerbuecher gemessen 28.09.: die RDF je Werk nennt `dcterms:rights`, und nicht alle sagen „Public domain in the USA.“; 5884 und 3002 sagen „Copyrighted. Read the copyright notice inside this book for details.“ | **Keine pauschale Kapsel mehr.** Kacheln ohne Kapsel; die Titelseite zeigt nach dem Oeffnen, was die RDF sagt: „Gemeinfrei“, „Urheberrechtlich geschuetzt, von Project Gutenberg frei verteilt“ oder „Rechtelage nicht angegeben“ (`FreeCatalog.gutenbergRightsLabel`). Die **Marke** „Project Gutenberg" darf nicht für eigene Werke verwendet werden; Quellennennung ist erlaubt und erfolgt an der Reihe |
| **archive.org: Hörbücher / Old Time Radio** | `lva:` | `licenseurl` **je Item vorhanden** (CC-Varianten, teils PD) | Die Lizenz aus dem Feld als kurze Bezeichnung; eine Angabe Public Domain heißt „Laut Quelle gemeinfrei“. Kein Feld ⇒ nach Erscheinungsjahr (siehe unten), ohne Siegel; eine abgelaufene US-Frist heißt „Gemeinfrei“ |
| **archive.org: georgeblood / Alte Schallplatten** | `lva:` | **Kein Lizenzfeld** (0 von 187.034). Die Fläche besteht nur aus Themen-Fächern, „Beliebt“ ist ihre Vereinigung (29.807, gemessen 25.10.2026), nie die ganze Sammlung | Nach Erscheinungsjahr gestaffelt (siehe unten): Frist abgelaufen, 2026 also bis 1925, „Gemeinfrei" · später die Fristen · ohne Jahr „nicht angegeben" + Link. **Nie** eine Lizenz behaupten |
| **Jamendo** | `jam:` | CC-Lizenz je Titel, ausdrücklich ausgewiesen | Die Lizenz je Titel + Pflicht-Attribution (Künstler, „via Jamendo", Backlink). Freie API nur **nicht-kommerziell** |
| **archive.org: Netlabels** | `lva:` | CC je Item | Wie Hörbücher: Feld als kurze Bezeichnung, kein Feld ⇒ nach Jahr, ohne Siegel |
| **Musopen (Wikimedia Commons)** | `mso:` | Lizenz je Datei (`pd`, `cc0` oder die Marke des Eigentümers); eine Datei mit anderer Angabe kommt nicht in die App | „Gemeinfrei“, „CC0“ oder „Laut Quelle gemeinfrei“ (`MusopenCatalog.Licence`) |

## Schutzfristen sind ortsabhängig — deshalb Fristen statt Urteil

Für **Tonaufnahmen** gilt:

| Rechtsraum | Frist | 2026 frei bis |
|---|---|---|
| Schweiz | 50 Jahre (Art. 39 URG) | ca. 1976 |
| EU | 70 Jahre (RL 2011/77/EU) | ca. 1956 |
| USA | 100 Jahre für 1923–1946 (Music Modernization Act) | 1925 |

Eine Aufnahme von 1945 ist in Zürich frei und in New York geschützt. Eine pauschale
Plakette wäre also irgendwo immer falsch. Die Regel in der App (pure
`FreeCatalog.rightsNote`, getestet):

1. **US-Frist abgelaufen** (die App rechnet aus dem laufenden Jahr, `usTermExpired`; 2026: bis 1925) → „Gemeinfrei". Selbst die längste Frist ist abgelaufen,
   die Aussage hält überall. **Gemessen: 408 der 4.271 Klassik-Titel.**
2. **Später** (2026: ab 1926) → die **Fristen benennen**, kein Urteil über den Titel:
   „Aufnahme von 1945. Tonaufnahmen sind in der Schweiz nach 50 Jahren frei, in der EU
   nach 70 und in den USA nach 100." **Gemessen: 1.021 Titel.**
3. **Kein Jahr** → „Rechtelage von der Quelle nicht angegeben" + Link.
   **Gemessen: 2.842 Titel.**
4. Ein vorhandenes `licenseurl` **schlägt alles** — eine ausgewiesene Lizenz ist eine
   Tatsache der Quelle.

**Ausdrücklich nicht gebaut: Umschalten nach Geräte-Region.** Die Region ist nicht die
Rechtsordnung des Hörers (Reise, ausländisches Konto, VPN); eine Aussage auf falscher
Regionsannahme wäre schlechter als die genannten Fristen. Und Ausblenden verwandelte eine
Anzeige-Frage in eine Zugangs-Frage: **Wir beschriften, wir sperren nicht.**

Werk und Aufnahme sind zwei Schichten — bei der Klassik ist die Komposition fast immer
frei, offen ist die Einspielung. Die Fristzeile spricht deshalb von *Tonaufnahmen*.

**Anwaltlich geprüft ist nichts davon.**

## Warum das Siegel mitentscheidet

Die Kapsel trug bei unbekannter Rechtelage ein `checkmark.seal`. **Ein Häkchen ist selbst
eine Behauptung** — es liest sich als Bestätigung. Unbekanntes trägt daher ein
Fragezeichen und den Link zur Quelle, damit man selbst nachsehen kann. Der Anbieter legt
für archive.org immer eine Zeichenkette ab, auch „Rechtelage nicht angegeben“; die
Detailseite zählt sie als keine Aussage und fällt auf das Erscheinungsjahr zurück
(`CatalogDetailExtras`, seit 25.10.2026).

## Grenzen, die nicht das Urheberrecht betreffen

- **78rpm / „Alte Schallplatten“:** im Gesamtbestand liegt NS-Material (u. a. das
  Horst-Wessel-Lied) und rassistisches Material der Zeit. Die Fläche besteht deshalb
  **nur aus Themen-Fächern** (Jazz, Oper, Klassik, Folk, Blues, Country, Tango, Swing,
  Gospel; Gegenmessung 0 von 46 Problemtreffern darin); „Beliebt“, die Reihe im
  Musik-Reiter, Start „Entdecken · Musik“ und der Bestand nehmen genau ihre Vereinigung
  (`shellacUnionQuery`), nie die ganze Sammlung (Vertragszeuge
  `ArchiveMusicContractTests`). Ein neues Fach braucht vorher seine Gegenmessung.
- **Position des Internet Archive ≠ unsere Position:** Deren Bewahrungszweck als
  US-Bibliothek trägt Argumente, die ein Client, der Endnutzern streamt, nicht hat. Aus
  „das Archiv hat es" folgt für uns nichts über die Rechtelage eines Titels.

## Verfahren bei einer neuen Quelle

1. Liefert sie ein Lizenzfeld **je Titel**? → Feld auf der Detailseite zeigen, als kurze Bezeichnung.
2. Trägt das Projekt-Prinzip die Aussage für den **gesamten** Bestand (LibriVox)?
   → dann und nur dann eine pauschale Angabe („Gemeinfrei“); der Geltungsraum steht in der
   Spalte der Quelle.
   Gutenberg traegt sie fuer seine Hoerbuecher NICHT (gemessen 28.09.): dort gilt
   Punkt 1 je Werk.
3. Weder noch? → „Rechtelage von der Quelle nicht angegeben" plus Link. Nie raten.
4. Zeile in dieser Tabelle ergänzen, **bevor** die Reihe gebaut wird.
