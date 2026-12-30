> [!WARNING]
> **Beta: noch nicht für den Einsatz gedacht.** Bitte testet die Programme bei Diensten und Übungen. Es gibt keine Garantie, dass sie fehlerfrei laufen oder dass die Zahlen stimmen.

# Drohnen-Programme

Installiert vier Programme für Drohneneinheiten auf einem Rechner im Fahrzeug und hält sie aktuell. Du wählst aus, welche du brauchst.

| Programm | Wofür | Adresse |
|---|---|---|
| [Drohnen Flugzeit Kalkulation](https://github.com/denni95112/drohnen-flugzeit-kalkulation) | Wann muss die Drohne umkehren? | `http://<Rechner>:5080` |
| [Gewässer-Drift](https://github.com/denni95112/gewaesser-drift) | Wo treibt jemand im Wasser? Nur Ostfriesland: Kanäle, Ems, Dollard | `http://<Rechner>:5090` |
| [Abgesucht-Karte](https://github.com/denni95112/abgesucht-karte) | Was haben die Kameras schon gesehen, wo ist noch eine Lücke? Bäume und Häuser nur in Niedersachsen | `http://<Rechner>:5100` |
| [Land-Suche](https://github.com/denni95112/land-suche) | Wo wird an Land zuerst gesucht, welche Busse und Bahnen kann die Person genommen haben? Ganz Deutschland | `http://<Rechner>:5110` |

> **Beta, in Erprobung.** Die Programme sind Rechenhilfen. Es entscheiden immer Pilot und Einsatzleitung.

Alle vier brauchen einen Zugang zu [UAV-BOS](https://beta.uav-bos.de/) für die Positionen der Drohnen. Land-Suche und Gewässer-Drift rechnen auch ohne.

## Installieren

**Raspberry Pi (4 oder 5, 64-Bit-System) oder Linux-PC mit Debian oder Ubuntu**

1. Im Terminal laden und starten:
   ```sh
   curl -fLO https://github.com/denni95112/drohnen-programme/releases/download/0.1.0-beta.1/drohnen-programme.sh && sudo bash drohnen-programme.sh
   ```
2. Mit der Leertaste auswählen, mit der Eingabetaste bestätigen

Gibt es schon ein neueres Installationsprogramm, holt es sich das beim Start selbst. Später genügt `sudo drohnen-programme`.

**Windows 10 oder 11**

1. `Drohnen-Programme-Windows.zip` vom [neuesten Release](https://github.com/denni95112/drohnen-programme/releases) laden und **entpacken**
2. `Drohnen-Programme.bat` doppelklicken. Windows warnt vor einem unbekannten Herausgeber: „Weitere Informationen“, „Trotzdem ausführen“
3. Nummern der Programme eintippen, mit der Eingabetaste bestätigen

Danach jedes Programm im Browser öffnen, ein Passwort festlegen und unter „Einstellungen“ die Adresse der API (`https://customer-api.uav-bos.de`) und den API-Key von UAV-BOS eintragen. Welche Rechte der Key braucht, steht dort. Andere Rechner, Tablets und Handys im selben Netz öffnen dieselbe Adresse.

Rechne je Programm mit rund 150 MB, für die Land-Suche mit 1 GB zusätzlich für den Fahrplan.

## Updates
Einmal am Tag sieht der Rechner nach neuen Versionen, wenn er Internet hat. Auf der Seite des Programms steht dann „Update“ neben „Einstellungen“.

- **Nichts installiert sich von selbst.** Ein Klick startet das Update. Läuft gerade eine Suche oder ein Flug, wird nicht aktualisiert. Danach noch einmal klicken.
- Vorher werden die Daten gesichert, die letzten drei Sicherungen bleiben.
- Startet die neue Version nicht oder geht mittendrin der Strom aus, läuft die vorige mit ihren Daten weiter.
- Alle auf einmal: `sudo drohnen-programme aktualisieren`, unter Windows noch einmal `Drohnen-Programme.bat`.

## Befehle
Linux im Terminal, zum Beispiel:

| | |
|---|---|
| `drohnen-programme liste` | Was ist installiert, was läuft? |
| `sudo drohnen-programme installieren landsuche` | ohne Menü: `flugzeit`, `drift`, `abgesucht`, `landsuche` |
| `sudo drohnen-programme aktualisieren landsuche --trotzdem` | auch während einer Suche oder eines Fluges |
| `sudo drohnen-programme entfernen drift` | Einstellungen und Daten bleiben |
| `sudo drohnen-programme kanal stabil` | keine Betas mehr (`beta` nimmt sie wieder mit) |

Unter Windows heißen sie genauso. In der Eingabeaufforderung im entpackten Ordner: `Drohnen-Programme.bat entfernen drift`, und `trotzdem` ohne Striche.

## Von Hand eingerichtet?
Den Dienst vorher **nicht** entfernen. Das Installationsprogramm findet ihn und übernimmt ihn mit allen Daten. Unter Windows kopiert es sie und lässt den alten Ordner unberührt.

## Wo liegt was?
| | Linux | Windows, unter `C:\Program Files\Drohnen-Programme` |
|---|---|---|
| Programme | `/opt/<Programm>` | `Flugzeit`, `Drift`, `Abgesucht`, `Landsuche` |
| Einstellungen und Daten, mit dem Key von UAV-BOS | `/var/lib/<Programm>` | `Daten` |
| Sicherungen und Verwaltung | `/var/lib/drohnen-programme`, `/etc/drohnen-programme` | `Verwaltung` |

## Alles entfernen
Das löscht auch alle Einstellungen, Daten und Sicherungen. Einen alten Ordner von Hand, zum Beispiel `C:\Flugzeit`, bitte selbst löschen: Darin liegt noch der Key von UAV-BOS.

**Linux**
```sh
sudo drohnen-programme entfernen flugzeit drift abgesucht landsuche
sudo systemctl disable --now drohnen-programme-suchen.timer drohnen-programme-reparieren.service
sudo rm -rf /var/lib/{flugzeit,drift,abgesucht,landsuche,drohnen-programme} /etc/drohnen-programme /etc/default/{flugzeit,drift,abgesucht,landsuche} /usr/local/bin/drohnen-programme /etc/systemd/system/drohnen-programme-*
sudo systemctl daemon-reload
```

**Windows**, in einer PowerShell als Administrator:
```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File "$env:ProgramFiles\Drohnen-Programme\Verwaltung\Drohnen-Programme.ps1" entfernen flugzeit drift abgesucht landsuche
if ($LASTEXITCODE -eq 0) {
    Unregister-ScheduledTask -TaskName 'Drohnen-Programme *' -Confirm:$false
    Remove-Item -Recurse -Force "$env:ProgramFiles\Drohnen-Programme"
}
```

## Was es tut und was nicht
- Es lädt nur Releases dieser fünf Repositories und prüft die Prüfsumme. Fehlende Werkzeuge wie `jq` holt es unter Linux aus den Paketquellen des Systems.
- Die Programme laufen als Dienste ohne besondere Rechte und dürfen nur in ihren Datenordner schreiben. Sie laden und ändern sich nie selbst, das macht dieses Installationsprogramm.
- Es sendet nichts über euch. GitHub sieht wie bei jeder Webseite eure IP-Adresse.
- Die Seiten laufen im Netz des Fahrzeugs über HTTP. Gebt die Ports nicht im Router frei.

## Für Entwickler
`gemeinsam/` enthält, was in allen vier Programmen gleich ist (Updates, „Über die App“, Changelog, Fußzeile, GitHub-Action). Nach einer Änderung verteilt `gemeinsam/verteilen.sh` es in die vier Projekte, die daneben liegen. `tests/` spielt alles gegen ein nachgebautes GitHub durch, auf echten Rechnern mit Linux und Windows in der GitHub-Action.

**Neue Version:** Nummer in `drohnen-programme.sh` und `Drohnen-Programme.ps1` erhöhen, `CHANGELOG.md` ergänzen, dann `git tag 0.1.0-beta.2` und den Tag pushen.

## Projekt und Kontakt
Dennis Bögner, [open-drone-tools.de](https://open-drone-tools.de/), [info@open-drone-tools.de](mailto:info@open-drone-tools.de). Fehler bitte unter „Issues“ melden, ohne Einsatzdaten. [Projekt unterstützen](https://www.buymeacoffee.com/denni95112)

## Lizenz
[MIT](LICENSE)
