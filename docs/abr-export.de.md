# Krita → Photoshop · ABR 6.2

[English](abr-export.en.md) · **Deutsch** · [Handbuch](../README.de.md)

**Experimentell ab v0.15.0.** FX und ein unabhängiger Leser konnten die erzeugten Dateien lesen. Import, Neustart und Zeichnen in Photoshop sowie der direkte Vergleich mit Originalabdrücken stehen aus.

## Druck und Variation im Entwicklungsstand

Bei Pixelpinseln mit Rasterspitze oder berechneter Form prüft FX Größe, Deckkraft und Winkel einzeln. Im Beispiel sind 40 % Mindestdurchmesser und 30 % Mindestdeckkraft eingestellt. Die Winkelvariation beträgt 35 %. Die Vorschau zeigt nur die Spitze. Die Wirkung beim Zeichnen kann abweichen.

![Druckminima und Winkelvariation in der Verlustanzeige](screenshots/abr-export-de.png)

| Krita-Einstellung | ABR 6.2 |
| --- | --- |
| Größe per Stiftdruck | `szVr` mit Drucksteuerung und `minimumDiameter` |
| Deckkraft per Stiftdruck | `opVr` mit Drucksteuerung und Minimum `Mnm ` |
| Zufällige Größe pro Abdruck | `szVr` mit Variation vom unteren Größenfaktor bis 100 % |
| Zufälliger Winkel pro Abdruck | `angleDynamics` mit symmetrischer Variation als Anteil einer vollen Drehung |

Pro Einstellung muss ein einzelner Sensor (`pressure` oder `fuzzy`) mit voller Stärke und einer lesbaren, steigenden Zweipunktkurve über den gesamten Eingabebereich vorliegen. Größe und Deckkraft müssen bei 100 % enden. Bei der Winkelvariation muss die Kurve um 50 % zentriert sein. Die Deckkraftkurve kann auch ohne den Schalter `PressureOpacity` aktiv sein.

FX zeigt die Übertragung als Annäherung an. Kombinierte Sensoren derselben Einstellung, mehrstufige Kurven und Flusssteuerung entfallen. Unlesbare Sensordaten sperren keine sonst geeignete Spitze. Bei einer Kombination aus Druck und Zufall für die Größe kann beispielsweise eine separate Winkelvariation erhalten bleiben.

## Berechnete Spitzen ab v0.16.0

Die Rasterausgabe ist seit v0.15.0 verfügbar. Ab v0.16.0 unterstützt FX zusätzlich runde und elliptische Standardspitzen des Krita-Pixelpinsels. In **Nach Photoshop…** kannst du beide Arten gemeinsam auswählen. Bei einer berechneten Spitze zeigt FX eine **Simulation**. Im Beispiel wird aus einem Achsenverhältnis von 0,5 eine Rundheit von 50 %. Der Kantenverlauf von 0,4 ergibt näherungsweise 40 % Härte.

![Simulation einer elliptischen Spitze mit 50 % Rundheit und angenäherter Härte](screenshots/abr-form-de.png)

FX liest die Hauptspitze aus `brush_definition` des Pixelpinsels (`paintbrush`, `auto_brush`, `BrushVersion="2"`). Zulässig ist genau ein `MaskGenerator` vom Typ `circle` mit `id="default"`, `spikes="2"`, voller Dichte und ohne Zufall. Durchmesser (1 bis 2.500 px), Achsenverhältnis (0,01 bis 1), Winkel und gleiche horizontale und vertikale Kantenverläufe (0 bis 1) müssen gültig sein. Rechtecke, Sterne, Gaußprofile, eigene Härtekurven und berechnete Spitzen anderer Werkzeuge bleiben gesperrt.

Die ABR speichert jede Form als `computedBrush` mit Durchmesser, Rundheit, Härte, Winkel und Abstand. Bei reinen Formdateien bleibt `samp` leer. Die Kantenglättung entfällt. Aus dem gespeicherten Härtewert lässt sich keine identische Kante in Photoshop ableiten.

## Was ankommt

Eine Vorgabe erhält einen eigenen Eintrag in `desc`. Eine Rasterspitze verweist per Kennung auf eine unkomprimierte 8-Bit-Maske in `samp`. Gleiche Masken mit gleichen Maßen teilen sich den Bildblock. Reihenfolge, Unicode-Namen und individuelle Einstellungen bleiben getrennt. Fehlt der Name, zeigt FX den Dateinamen als Ersatz an. Namen über 4.095 UTF-16-Codeeinheiten sind gesperrt.

| Quelle | Ausgabe |
| --- | --- |
| Einkanalige 8-Bit-GBR | Deckkraftwerte unverändert |
| Deckende 8-Bit-PNG mit gleichen RGB-Kanälen | Deckkraft = 255 − Grauwert. Weiß bleibt transparent. |
| Fester Abstand von 0,01 bis 10 | Faktor × 100 in Prozent. Automatischer oder unklarer Abstand erhält sichtbar 25 %. |
| Größe der Rasterspitze | Längste Kante × Skalierung, angenähert. Außerhalb von 1 bis 2.500 px oder bei fehlender Skalierung gilt die Originalkante. |
| Winkel | Bogenmaß in Grad zwischen −180° und 180° umgerechnet. Drehrichtung ungeprüft. Bei Rasterspitzen ersetzt 0° einen fehlenden Wert. |
| Werkzeug, Streuung, Maskenpinsel und Texturen | Entfallen. Ein Verwischpinsel liefert zum Beispiel nur die vereinfachte Hauptspitze. |

GIH-Folgen, SVG, Farbe, PNG-Transparenz, leere Masken und nicht eindeutig aufgelöste Hauptspitzen bleiben gesperrt. Weder die KPP-Vorschau noch ein Muster ersetzt die Spitze. FX greift nur auf die eingebetteten oder im Bundle zugeordneten Daten zu.

Maximal 2.500 px pro Kante, 20.000 Vorgaben und 512 MiB pro ABR sind Grenzen dieser Ausgabe. FX skaliert das Maskenbild nicht. Für die Masken fallen je unterschiedlicher Spitze Breite × Höhe Bytes an, dazu kommen Kopf- und Vorgabendaten. FX schreibt die Masken nacheinander in eine temporäre Datei im Zielordner und prüft zuvor die Quellen per SHA-256. Erst nach erfolgreichem Schreiben wird eine bestätigte Zieldatei ersetzt. Der ABR-v2-Export im Pack bleibt erhalten.

## Prüfung unter Windows

| Auswahl | Vorgaben in der ABR | Eindeutige Masken |
| --- | ---: | ---: |
| Synthetische Rasterauswahl | 6 von 11 | 4 |
| Synthetische Formen | 5 von 20 | 0 |
| Gemischte Auswahl | 4 von 4 | 1 |
| [Zehn Krita-Referenzdateien](krita-formatpruefung.md) | 68 von 261 | 35 |
| [Aus Photoshop nach Krita übertragenes Sammlungspaket](krita-export.de.md) | 217 von 217 | 88 |

FX und [ag-psd](https://github.com/Agamnentzar/ag-psd/blob/master/src/abr.ts) 34.4.2 lasen die Ausgaben. Namen, Reihenfolge sowie Maße und SHA-256 der Rasterdeckkraftwerte stimmten mit den ausgewählten Quellen überein. ag-psd bestätigte die geplanten Werte für Abstand, Winkel und Größe. Die synthetische Probe enthält drei Verweise auf dieselbe Maske mit 1 %, 50 % und 60 % Abstand. Der Rückweg prüft die Krita-Daten des Pakets. Bereits beim ersten Export entfallene Eigenschaften bleiben verloren.

Von 140 berechneten Hauptspitzen der zehn Referenzdateien erfüllten 24 die Kriterien (21 Kreise und drei Ellipsen). Acht haben einen festen Abstand, 16 verwenden den Ersatzwert für Automatik. Die 44 bisherigen Rastervorgaben bleiben verfügbar. Bei der Prüfung von v0.16.0 waren die reinen Rasterausgaben mit 6, 44 und 190 Vorgaben bytegleich mit den Exporten von v0.15.0.

### Prüfung der Dynamik

| Auswahl | Größendruck | Deckkraftdruck | Größenvariation | Winkelvariation |
| --- | ---: | ---: | ---: | ---: |
| 68 Krita-Vorgaben | 9 | 6 | 2 | 5 |
| 217 Rückkonvertierungen | 34 | 22 | 28 | 183 |

Mehrfachzählung ist möglich. 20 der 68 und 211 der 217 Vorgaben erhielten mindestens eine Steuerung. Beim Rückweg entfiel in 155 Fällen die kombinierte Größensteuerung. Die jeweils übrigen 48 und 6 Vorgaben ergaben als separate Auswahl bytegleiche Dateien zum Stand von v0.16.0.

FX und ag-psd prüften die Steuerungen und Prozentwerte mit einer Toleranz unter 0,00001 Prozentpunkten. 14 synthetische Krita-Fälle und 15 Kontrollen aus [motion.abr](../tests/motion.abr) prüfen auch deaktivierte, kombinierte und beschädigte Einstellungen. Die 15 Kontrollen durchlaufen ABR → Krita-Bundle → ABR.

Ein separater Vergleich der 27 berechneten Vorgaben mit den [sechs ursprünglichen ABR-Dateien](abr-formatpruefung.md) bestätigte Namen, Reihenfolge, Durchmesser, Rundheit, Härte, Winkel und Abstand. Die größte numerische Differenz lag unter 0,00001. Von diesen Vorgaben hatten im Krita-Bundle 20 einen aktiven Maskenpinsel und 18 eine Textur. Beide Eigenschaften entfallen. Die 217 Einträge belegen die Übertragung der Grundvorgaben.

Die [sieben Kontrollformen](krita-export.de.md) durchliefen ABR → Krita-Bundle → ABR. Bei 50 % gespeicherter Rundheit ergaben die früheren Krita-Abdrücke bei 64 px ein Achsenverhältnis von etwa 0,494. Die gedrehten Ellipsen lagen bei ±30,03° für ±30° in der Datei. Das ist ein Vergleich mit Krita. Die Wirkung in Photoshop bleibt offen.

Mit `-Stress` schreibt der Test dieselbe 2.500-px-Form 20.000-mal und liest sie wieder ein. Die Datei belegte 5.500.064 Bytes ohne Bildmasken. Das prüft die Höchstzahl der Ausgabe. Der Speicherbedarf beim Öffnen von 20.000 verschiedenen KPP-Dateien wurde dabei nicht gemessen.

Nach dem [Build](../README.de.md#aus-dem-quellcode-bauen) läuft [Test-AbrExport.ps1](../tests/Test-AbrExport.ps1) ohne weitere Abhängigkeiten. Er prüft auch den Dialog in beiden Sprachen und Designs, geänderte Quellen, Abbruch, gesperrte Ziele, wiederholte Ausgabe und die rechnerische Dateigrenze mit einem versetzten Teststream. Die Testdateien stammen aus [make-krita-fixtures.py](../tests/make-krita-fixtures.py).

Für die optionale unabhängige Prüfung mit Node.js im Projektordner diese Befehle ausführen.

~~~powershell
npm.cmd install --prefix .\dist\independent --ignore-scripts --no-save ag-psd@34.4.2
powershell.exe -STA -NoProfile -ExecutionPolicy Bypass -File .\tests\Test-AbrExport.ps1 -Independent
~~~

`-SampleFolder` ergänzt einen Ordner mit den zehn Referenzdateien. `-Collection` ergänzt das separat benötigte Sammlungspaket mit 217 Vorgaben. Die Anwendung benötigt weder Node.js noch ag-psd.

**Offen in Photoshop.** Datei über das Pinselmenü importieren, Photoshop neu starten, Vorgaben einzeln auswählen und zeichnen. Namen, Zuordnung, Einzelabdrücke, Abstand, Durchmesser und Drehrichtung mit dokumentierten Krita-Proben vergleichen. Mit einem Stift leichten, mittleren und vollen Druck prüfen. Bei gleicher Größe und gleichem Abstand mehrere Abdrücke für Größen- und Winkelvariation vergleichen. Für die Strichwirkung fehlt bislang ein direkter Nachweis.
