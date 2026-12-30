# Drohnen-Programme

Installiert vier Programme für Drohneneinheiten auf einem Rechner im Fahrzeug und hält sie aktuell. Du wählst aus, welche du brauchst.

| Programm | Wofür | Adresse |
|---|---|---|
| [Drohnen Flugzeit Kalkulation](https://github.com/denni95112/drohnen-flugzeit-kalkulation) | Wann muss die Drohne umkehren? | `http://<Rechner>:5080` |
| [Gewässer-Drift](https://github.com/denni95112/gewaesser-drift) | Wo treibt jemand im Wasser? Nur Ostfriesland: Kanäle, Ems, Dollard | `http://<Rechner>:5090` |
| [Abgesucht-Karte](https://github.com/denni95112/abgesucht-karte) | Was haben die Kameras schon gesehen, wo ist noch eine Lücke? Bäume und Häuser nur in Niedersachsen | `http://<Rechner>:5100` |
| [Land-Suche](https://github.com/denni95112/land-suche) | Wo wird an Land zuerst gesucht, welche Busse und Bahnen kann die Person genommen haben? Ganz Deutschland | `http://<Rechner>:5110` |

> **Beta, in Erprobung.** Die Programme sind Rechenhilfen. Es entscheiden immer Pilot und Einsatzleitung.

Alle vier brauchen einen Zugang zu [UAV-BOS](https://uav-bos.de) für die Positionen der Drohnen. Land-Suche und Gewässer-Drift rechnen auch ohne.

## Installieren

**Raspberry Pi (4 oder 5, 64-Bit-System) oder Linux-PC mit Debian oder Ubuntu**

1. `drohnen-programme.sh` vom [neuesten Release](https://github.com/denni95112/drohnen-programme/releases) laden
2. `sudo bash drohnen-programme.sh`
3. Mit der Leertaste auswählen, mit der Eingabetaste bestätigen

**Windows 10 oder 11**

1. `Drohnen-Programme-Windows.zip` vom [neuesten Release](https://github.com/denni95112/drohnen-programme/releases) laden und **entpacken**
2. `Drohnen-Programme.bat` doppelklicken. Windows warnt vor einem unbekannten Herausgeber: „Weitere Informationen“, „Trotzdem ausführen“
3. Nummern der Programme eintippen, mit der Eingabetaste bestätigen

Danach jedes Programm im Browser öffnen, ein Passwort festlegen und unter „Einstellungen“ Adresse und Key von UAV-BOS eintragen. Andere Rechner, Tablets und Handys im selben Netz öffnen dieselbe Adresse.

Rechne je Programm mit rund 150 MB, für die Land-Suche mit 1 GB zusätzlich für den Fahrplan.

## Updates
Einmal am Tag sieht der Rechner nach neuen Versionen, wenn er Internet hat. Auf der Seite des Programms steht dann „Update“ neben „Einstellungen“.

- **Nichts installiert sich von selbst.** Ein Klick startet das Update, und nicht während einer laufenden Suche oder eines Fluges.
- Vorher werden die Daten gesichert, die letzten drei Sicherungen bleiben.
- Startet die neue Version nicht, läuft die vorige mit ihren Daten weiter.
- Alle auf einmal: `sudo drohnen-programme aktualisieren`, unter Windows noch einmal `Drohnen-Programme.bat`.

## Befehle (Linux)
| | |
|---|---|
| `drohnen-programme liste` | Was ist installiert, was läuft? |
| `sudo drohnen-programme installieren landsuche` | ohne Menü: `flugzeit`, `drift`, `abgesucht`, `landsuche` |
| `sudo drohnen-programme entfernen drift` | Einstellungen und Daten bleiben |
| `sudo drohnen-programme kanal stabil` | keine Betas mehr (`beta` nimmt sie wieder mit) |
| `sudo drohnen-programme schluessel` | Zugang, solange die Repositories nicht öffentlich sind |

Unter Windows heißen sie genauso: `Drohnen-Programme.ps1 liste` in einer PowerShell als Administrator. Es liegt danach unter `C:\Program Files\Drohnen-Programme`.

## Was es tut und was nicht
- Es lädt nur Releases dieser fünf Repositories und prüft die Prüfsumme.
- Die Programme laufen als Dienste ohne besondere Rechte und dürfen nur in ihren Datenordner schreiben. Sie laden und ändern sich nie selbst, das macht dieses Installationsprogramm.
- Es sendet nichts über euch. GitHub sieht wie bei jeder Webseite eure IP-Adresse.
- Die Seiten laufen im Netz des Fahrzeugs über HTTP. Gebt die Ports nicht im Router frei.

## Entwickeln
`gemeinsam/` enthält, was in allen vier Programmen gleich ist (Update-Karte, Schnittstelle, Tests, GitHub-Action). `tests/` spielt alles gegen ein nachgebautes GitHub durch, auf echten Rechnern mit Linux und Windows in der GitHub-Action.

## Lizenz
[MIT](LICENSE)
