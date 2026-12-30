#!/bin/bash
# shellcheck disable=SC1111,SC2010
# Spielt alles auf einem Rechner mit systemd durch, den man danach wegwerfen kann: sudo tests/pruefen.sh <Ordner mit Paketen> <erste Version> <zweite Version>
# Der Ordner hat <Repository>/<Version>/<Dateien des Releases> für flugzeit und landsuche.
set -uo pipefail
[ "$(id -u)" = 0 ] || exit 1
HERE=$(cd "$(dirname "$0")/.." && pwd)
PACKAGES=$1 NEW=9.0.0-beta.1
WORK=$(mktemp -d -p /var/tmp)
cp "$HERE/drohnen-programme.sh" "$WORK/start.sh"
export DP_API=http://127.0.0.1:5200 DP_TOKEN=
BAD=0
ok() { if [ "$2" = "$3" ]; then echo "ok    $1"; else echo "FEHLT $1: „$2“ statt „$3“"; BAD=$((BAD + 1)); fi; }
has() { if grep -qF -- "$3" <<<"$2"; then echo "ok    $1"; else echo "FEHLT $1: „$3“ steht nicht in: $2"; BAD=$((BAD + 1)); fi; }
until_() { for _ in $(seq 90); do [ "$(eval "$2")" = "$3" ] && { echo "ok    $1"; return; }; sleep 1; done; echo "FEHLT $1: „$(eval "$2")“ statt „$3“"; BAD=$((BAD + 1)); }
trap 'kill $SERVER 2>/dev/null; rm -rf "$WORK"' EXIT

R=$WORK/repos
mkdir -p "$R"
add() { mkdir -p "$R/$1"; cp -r "$PACKAGES/$1/$2" "$R/$1/$2"; }
FLUG=$(ls "$PACKAGES/drohnen-flugzeit-kalkulation" | grep -v '^9') LAND=$(ls "$PACKAGES/land-suche" | grep -v '^9')
add drohnen-flugzeit-kalkulation "$FLUG"; add land-suche "$LAND"
python3 "$HERE/tests/github.py" 5200 "$R" geheim & SERVER=$!
sleep 1
version() { curl -sf -m 3 "http://localhost:$1/api/session" | jq -r .version; }
C=(curl -s -m 10 -b "$WORK/kekse" -c "$WORK/kekse" -H X-Requested-With:x -H Content-Type:application/json)
state() { "${C[@]}" "http://localhost:$1/api/update" | jq -r ".$2"; }

echo "== Ohne Schlüssel"
OUT=$(bash "$WORK/start.sh" installieren flugzeit 2>&1); ok "schlägt fehl" $? 1; has "sagt warum" "$OUT" "fehlt der Zugangsschlüssel"
echo geheim | bash "$WORK/start.sh" schluessel
ok "nur root liest den Schlüssel" "$(stat -c %a:%U /etc/drohnen-programme/token)" 600:root
OUT=$(bash "$WORK/start.sh" installieren quatsch 2>&1); has "falscher Name" "$OUT" "gibt es nicht"

echo "== Installieren"
bash "$WORK/start.sh" installieren flugzeit landsuche; ok "zwei Programme" $? 0
ok "Flugzeit läuft" "$(version 5080)" "$FLUG"; ok "Land-Suche läuft" "$(version 5110)" "$LAND"
ok "Drift nicht" "$(systemctl is-active drift)" inactive
ok "tägliche Suche" "$(systemctl is-active drohnen-programme-suchen.timer)" active
ok "nichts aus dem Release-Text ausgeführt" "$(ls /tmp/boese 2>/dev/null)" ""
mkdir -p /etc/systemd/system/drohnen-programme-wunsch@.service.d; printf '[Service]\nEnvironment=DP_API=%s\n' "$DP_API" > /etc/systemd/system/drohnen-programme-wunsch@.service.d/test.conf; systemctl daemon-reload

echo "== Suche auf der Seite"
"${C[@]}" -d '{"password":"Testpasswort"}' http://localhost:5110/api/setup
ok "nichts Neues" "$(state 5110 available)" null
ok "gerade installiert" "$(state 5110 state)" "done"
add land-suche "$NEW"
"${C[@]}" -d '{"action":"suchen"}' http://localhost:5110/api/update
until_ "neue Version gefunden" "state 5110 available" "$NEW"
has "Text des Releases" "$(state 5110 notes)" "„Größer“ & 'besser'"
"${C[@]}" -X PUT -d "{\"place\":[53.4,7.3],\"latest\":$(($(date +%s) - 3600)),\"what\":\"child\"}" http://localhost:5110/api/search > /dev/null
has "nicht während einer Suche" "$("${C[@]}" -d '{"action":"aktualisieren"}' http://localhost:5110/api/update)" "Es läuft eine Suche"
"${C[@]}" -X DELETE http://localhost:5110/api/search
"${C[@]}" -X PUT -d '{"unitName":"Einheit Test","maxDistance":7700}' http://localhost:5110/api/settings
has "nicht ohne Anmeldung" "$(curl -s -H X-Requested-With:x -H Content-Type:application/json -d '{"action":"aktualisieren"}' http://localhost:5110/api/update)" "melde dich an"

echo "== Aktualisieren mit dem Knopf"
"${C[@]}" -d '{"action":"aktualisieren"}' http://localhost:5110/api/update
until_ "neue Version läuft" "version 5110" "$NEW"
until_ "steht auf der Seite" "state 5110 state" "done"
ok "Einstellungen sind noch da" "$("${C[@]}" http://localhost:5110/api/settings | jq -r .maxDistance)" 7700
ok "Flugzeit blieb" "$(version 5080)" "$FLUG"
ok "Sicherung" "$(ls /var/lib/drohnen-programme/sicherung | grep -c landsuche)" 1

echo "== Eigener Port bleibt"
echo 'Urls=http://*:6080' > /etc/default/flugzeit; systemctl restart flugzeit; sleep 3
add drohnen-flugzeit-kalkulation "$NEW"
drohnen-programme aktualisieren flugzeit; ok "aktualisiert" $? 0
ok "auf dem eigenen Port" "$(version 6080)" "$NEW"

echo "== Kaputte Version"
broken() { # Version, was
    local a
    mkdir -p "$R/land-suche/$1"
    a="landsuche-$1-linux-$([ "$(uname -m)" = aarch64 ] && echo arm64 || echo x64)"
    mkdir "$WORK/bau"; tar -C "$WORK/bau" -xzf "$PACKAGES/land-suche/$NEW/landsuche-$NEW-${a##*-linux-}.tar.gz" 2>/dev/null || tar -C "$WORK/bau" -xzf "$PACKAGES/land-suche/$NEW/landsuche-$NEW-linux-${a##*-}.tar.gz"
    mv "$WORK/bau"/* "$WORK/bau/$a"; echo "$1" > "$WORK/bau/$a/VERSION"
    # Sie zerstört auch noch die Einstellungen
    printf '#!/bin/sh\nrm -f /var/lib/landsuche/landsuche.sqlite\nexit 1\n' > "$WORK/bau/$a/Landsuche"
    tar -C "$WORK/bau" -czf "$R/land-suche/$1/$a.tar.gz" "$a"; rm -rf "$WORK/bau"
    (cd "$R/land-suche/$1" && sha256sum -- *.tar.gz > SHA256SUMS.txt)
}
broken 9.0.0-beta.2
OUT=$(drohnen-programme aktualisieren landsuche 2>&1); ok "schlägt fehl" $? 1; has "sagt was ist" "$OUT" "Die vorige Version läuft wieder"
ok "alte Version läuft" "$(version 5110)" "$NEW"
ok "Einstellungen gerettet" "$("${C[@]}" http://localhost:5110/api/settings | jq -r .maxDistance)" 7700
ok "auf der Seite" "$(state 5110 state)" failed
ok "keine Reste" "$(ls -d /opt/*.alt* /opt/*.neu /var/lib/landsuche.* /var/lib/drohnen-programme/laden.* 2>/dev/null)" ""

echo "== Beschädigtes Paket"
rm -rf "$R/land-suche/9.0.0-beta.2"; broken 9.0.0-beta.3; echo x >> "$(ls "$R"/land-suche/9.0.0-beta.3/*.tar.gz)"
OUT=$(drohnen-programme aktualisieren landsuche 2>&1); has "wird nicht benutzt" "$OUT" "beschädigt"
ok "läuft weiter" "$(version 5110)" "$NEW"

echo "== Paket mit falschem Inhalt"
rm -rf "$R/land-suche/9.0.0-beta.3"; cp -r "$R/land-suche/$NEW" "$R/land-suche/9.0.0-beta.4"
(cd "$R/land-suche/9.0.0-beta.4" && for f in *beta.1*; do mv "$f" "${f/beta.1/beta.4}"; done; sha256sum -- *.tar.gz *.zip > SHA256SUMS.txt)
OUT=$(drohnen-programme aktualisieren landsuche 2>&1); has "Paket mit falschem Ordner" "$OUT" "Es ist nichts geändert"
ok "läuft weiter" "$(version 5110)" "$NEW"
rm -rf "$R/land-suche/9.0.0-beta.4"

echo "== Fremde Dateien im Datenordner"
ln -s /etc/shadow /var/lib/landsuche/update-wunsch; sleep 4
ok "Verknüpfung wird nur entfernt" "$(ls /var/lib/landsuche/update-wunsch 2>/dev/null; stat -c %s /etc/shadow | grep -c .)" 1
ok "läuft weiter" "$(version 5110)" "$NEW"

echo "== Kanal und Installationsprogramm"
drohnen-programme kanal stabil
OUT=$(drohnen-programme aktualisieren landsuche 2>&1); has "ohne Betas gibt es nichts" "$OUT" "ohne Beta"
drohnen-programme kanal beta
mkdir -p "$R/drohnen-programme/9.0.0-beta.1"; sed 's/^SCRIPT_VERSION=.*/SCRIPT_VERSION=9.0.0-beta.1/' "$HERE/drohnen-programme.sh" > "$R/drohnen-programme/9.0.0-beta.1/drohnen-programme.sh"
(cd "$R/drohnen-programme/9.0.0-beta.1" && sha256sum drohnen-programme.sh > SHA256SUMS.txt)
OUT=$(drohnen-programme aktualisieren 2>&1); ok "erneuert sich selbst" "$(drohnen-programme --version)" 9.0.0-beta.1; has "und macht weiter" "$OUT" "Land-Suche ist aktuell"

echo "== Während einer Suche, auch wenn sie erst beim Laden beginnt"
cp -r "$R/land-suche/$NEW" "$WORK/alt"; ZIEL=9.0.0-beta.5; good() { # Version: eine, die läuft
    mkdir -p "$R/land-suche/$1" "$WORK/bau"; local a; a="landsuche-$1-linux-$([ "$(uname -m)" = aarch64 ] && echo arm64 || echo x64)"
    tar -C "$WORK/bau" -xzf "$PACKAGES/land-suche/$NEW/landsuche-$NEW-linux-${a##*-}.tar.gz"; mv "$WORK/bau"/* "$WORK/bau/$a"; echo "$1" > "$WORK/bau/$a/VERSION"
    tar -C "$WORK/bau" -czf "$R/land-suche/$1/$a.tar.gz" "$a"; rm -rf "$WORK/bau"; (cd "$R/land-suche/$1" && sha256sum -- *.tar.gz > SHA256SUMS.txt); }
good $ZIEL
"${C[@]}" -X PUT -d "{\"place\":[53.4,7.3],\"latest\":$(($(date +%s) - 3600)),\"what\":\"child\"}" http://localhost:5110/api/search > /dev/null
OUT=$(drohnen-programme aktualisieren landsuche 2>&1); has "wartet" "$OUT" "Es läuft eine Suche"; ok "alte Version" "$(cat /opt/landsuche/VERSION)" "$NEW"
"${C[@]}" -X DELETE http://localhost:5110/api/search

echo "== Stecker gezogen, an vielen Stellen"
rounds() { # Anzahl, Version, was am Ende laufen darf
    local n t before
    for n in $(seq "$1"); do
        before=$(cat /opt/landsuche/VERSION)
        t=$(awk -v n="$n" -v all="$1" 'BEGIN { printf "%.2f", 0.3 + n * '"$4"' / all }')
        setsid drohnen-programme aktualisieren landsuche > /dev/null 2>&1 & local p=$!
        sleep "$t"; kill -KILL -- "-$p" 2>/dev/null; wait $p 2>/dev/null
        # So startet der Rechner danach
        systemctl stop landsuche 2>/dev/null; drohnen-programme reparieren > /dev/null 2>&1; systemctl start landsuche
        for _ in $(seq 20); do [ -n "$(version 5110)" ] && break; sleep 0.5; done
        local now set left; now=$(cat /opt/landsuche/VERSION 2>/dev/null) set=$("${C[@]}" http://localhost:5110/api/settings | jq -r .maxDistance 2>/dev/null) left=$(ls -d /opt/*.neu /opt/*.alt /var/lib/landsuche.* /var/lib/drohnen-programme/laden.* /var/lib/drohnen-programme/laufend/* 2>/dev/null)
        if [ -z "$(version 5110)" ] || [ "$set" != 7700 ] || [ -n "$left" ] || { [ "$now" != "$before" ] && [ "$now" != "$3" ]; }; then echo "FEHLT nach $t s: Version „$now“, Einstellung „$set“, Reste „$left“"; BAD=$((BAD + 1)); fi
        echo "$t s: $before -> $now"
    done
}
rounds 14 $ZIEL $ZIEL 9
rm -rf "$R/land-suche/$ZIEL"; broken 9.0.0-beta.6; rounds 14 9.0.0-beta.6 keine 12
rm -rf "$R/land-suche/9.0.0-beta.6"; good $ZIEL; drohnen-programme aktualisieren landsuche > /dev/null; ok "danach geht es ganz normal" "$(cat /opt/landsuche/VERSION)" $ZIEL

echo "== Fenster geschlossen"
good 9.0.0-beta.7; setsid drohnen-programme aktualisieren landsuche > /dev/null 2>&1 & P=$!
until [ -e /var/lib/drohnen-programme/laufend/landsuche ]; do sleep 0.05; done; kill -HUP -- "-$P"; wait $P
ok "wird trotzdem fertig" "$(cat /opt/landsuche/VERSION) $(systemctl is-active landsuche)" "9.0.0-beta.7 active"

echo "== Sicherung mit falscher Uhr"
for n in 1 2 3; do touch -d 2030-01-0$n "/var/lib/drohnen-programme/sicherung/landsuche-x-$n.tar.gz"; done
broken 9.0.0-beta.8; drohnen-programme aktualisieren landsuche > /dev/null 2>&1
ok "Einstellungen gerettet" "$("${C[@]}" http://localhost:5110/api/settings | jq -r .maxDistance)" 7700; rm -rf "$R/land-suche/9.0.0-beta.8"

echo "== Abgelaufener Schlüssel, öffentliche Repositories"
kill $SERVER; python3 "$HERE/tests/github.py" 5200 "$R" "" abgelaufen & SERVER=$!; sleep 1
OUT=$(drohnen-programme aktualisieren landsuche 2>&1); has "geht trotzdem" "$OUT" "ist aktuell"
kill $SERVER; sleep 1; OUT=$(drohnen-programme aktualisieren landsuche 2>&1); has "ohne Netz" "$OUT" "nicht erreichbar"; ok "Schlüssel bleibt" "$(cat /etc/drohnen-programme/token)" geheim
python3 "$HERE/tests/github.py" 5200 "$R" geheim & SERVER=$!; sleep 1

echo "== Entfernen"
drohnen-programme entfernen landsuche
ok "Dienst ist weg" "$(systemctl is-active landsuche)" inactive
ok "Daten sind noch da" "$(ls /var/lib/landsuche/landsuche.sqlite)" /var/lib/landsuche/landsuche.sqlite
drohnen-programme liste
drohnen-programme installieren landsuche; ok "wieder da mit den alten Einstellungen" "$("${C[@]}" http://localhost:5110/api/settings | jq -r .maxDistance)" 7700

echo; if [ $BAD = 0 ]; then echo "Alles in Ordnung."; else echo "$BAD Fehler."; exit 1; fi
