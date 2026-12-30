# Krita → Photoshop · ABR 6.2

[English](abr-export.en.md) · **Deutsch** · [Handbuch](../README.de.md)

**Experimentell im Entwicklungsstand.** FX und ein unabhängiger Leser konnten die erzeugten Dateien lesen. Die praktische Abnahme in Photoshop steht aus. Die Funktion ist in v0.14.0 noch nicht enthalten.

## Was ankommt

Eine Vorgabe erhält einen eigenen Eintrag in `desc`. Ihre Hauptspitze verweist per Kennung auf eine unkomprimierte 8-Bit-Maske in `samp`. Gleiche Masken mit gleichen Maßen teilen sich den Bildblock. Reihenfolge, Unicode-Namen und individuelle Einstellungen bleiben getrennt. Fehlt der Name, zeigt FX den Dateinamen als Ersatz an. Namen über 4.095 UTF-16-Codeeinheiten sind gesperrt.

| Quelle | Ausgabe |
| --- | --- |
| Einkanalige 8-Bit-GBR | Deckkraftwerte unverändert |
| Deckende 8-Bit-PNG mit gleichen RGB-Kanälen | Deckkraft = 255 − Grauwert. Weiß bleibt transparent. |
| Fester Abstand von 0,01 bis 10 | Faktor × 100 in Prozent. Automatischer oder unklarer Abstand erhält sichtbar 25 %. |
| Größe | Längste Kante × Skalierung, angenähert. Außerhalb von 1 bis 2.500 px oder bei fehlender Skalierung gilt die Originalkante. |
| Winkel | Bogenmaß in Grad zwischen −180° und 180° umgerechnet. Drehrichtung ungeprüft. Fehlende Werte erhalten 0°. |
| Werkzeug, Druck, Streuung, Maskenpinsel und Texturen | Entfallen. Ein Verwischpinsel liefert zum Beispiel nur die vereinfachte Hauptspitze. |

Berechnete Formen, GIH-Folgen, SVG, Farbe, PNG-Transparenz, leere Masken und nicht eindeutig aufgelöste Hauptspitzen bleiben gesperrt. Weder die KPP-Vorschau noch ein Muster ersetzt die Spitze. FX greift nur auf die eingebetteten oder im Bundle zugeordneten Daten zu.

Maximal 2.500 px pro Kante, 20.000 Vorgaben und 512 MiB pro ABR sind Grenzen dieser Ausgabe. FX skaliert das Maskenbild nicht. Für die Masken fallen je unterschiedlicher Spitze Breite × Höhe Bytes an, dazu kommen Kopf- und Vorgabendaten. FX schreibt die Masken nacheinander in eine temporäre Datei im Zielordner und prüft zuvor die Quellen per SHA-256. Erst nach erfolgreichem Schreiben wird eine bestätigte Zieldatei ersetzt. Der ABR-v2-Export im Pack bleibt erhalten.

## Prüfung unter Windows

| Auswahl | Vorgaben in der ABR | Eindeutige Masken |
| --- | ---: | ---: |
| Synthetische KPP und Bundle | 6 von 11 | 4 |
| [Zehn Krita-Referenzdateien](krita-formatpruefung.md) | 44 von 261 | 35 |
| [Aus Photoshop nach Krita übertragenes Sammlungspaket](krita-export.de.md) | 190 von 217 | 88 |

FX und [ag-psd](https://github.com/Agamnentzar/ag-psd/blob/master/src/abr.ts) 34.4.2 lasen alle drei Ausgaben. Namen, Reihenfolge, Abmessungen und SHA-256 der Deckkraftwerte stimmten mit den ausgewählten Quellen überein. ag-psd bestätigte die geplanten Werte für Abstand, Winkel und Größe. Die synthetische Probe enthält drei Verweise auf dieselbe Maske mit 1 %, 50 % und 60 % Abstand. Der Rückweg prüft die Krita-Daten des Pakets. Bereits beim ersten Export entfallene Eigenschaften bleiben verloren.

Nach dem [Build](../README.de.md#aus-dem-quellcode-bauen) läuft [Test-AbrExport.ps1](../tests/Test-AbrExport.ps1) ohne weitere Abhängigkeiten. Er prüft auch den Dialog in beiden Sprachen und Designs, geänderte Quellen, Abbruch, gesperrte Ziele, wiederholte Ausgabe und die rechnerische Dateigrenze mit einem versetzten Teststream. Die Testdateien stammen aus [make-krita-fixtures.py](../tests/make-krita-fixtures.py).

Für die optionale unabhängige Prüfung mit Node.js im Projektordner diese Befehle ausführen.

~~~powershell
npm.cmd install --prefix .\dist\independent --ignore-scripts --no-save ag-psd@34.4.2
powershell.exe -STA -NoProfile -ExecutionPolicy Bypass -File .\tests\Test-AbrExport.ps1 -Independent
~~~

`-SampleFolder` ergänzt einen Ordner mit den zehn Referenzdateien. `-Collection` ergänzt das separat benötigte Sammlungspaket mit 217 Vorgaben. Die Anwendung benötigt weder Node.js noch ag-psd.

**Offen in Photoshop.** Datei über das Pinselmenü importieren, Photoshop neu starten, Vorgaben einzeln auswählen und zeichnen. Namen, Zuordnung, Einzelabdrücke, Abstand, Durchmesser und Drehrichtung mit dokumentierten Krita-Proben vergleichen. Für die Strichwirkung fehlt bislang ein direkter Nachweis.
