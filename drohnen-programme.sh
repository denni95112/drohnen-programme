#!/bin/bash
# shellcheck disable=SC1111
# Installiert und aktualisiert die Drohnen-Programme auf Raspberry Pi OS, Debian und Ubuntu (64-Bit).
#
#   sudo bash drohnen-programme.sh                       Menü
#   sudo drohnen-programme installieren flugzeit drift   ohne Menü
#   sudo drohnen-programme aktualisieren                 alle installierten
#   sudo drohnen-programme --hilfe
set -euo pipefail
export LC_ALL=C.UTF-8 PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
umask 022

SCRIPT_VERSION=0.1.0-beta.1
OWNER=${DP_OWNER:-denni95112}
API=${DP_API:-https://api.github.com}
CONFIG=/etc/drohnen-programme
STATE=/var/lib/drohnen-programme
COMMAND=/usr/local/bin/drohnen-programme
PROGRAMS=(flugzeit drift abgesucht landsuche)

# Name, Repository, Port, Datei, ein Satz
info() {
    case "$1:$2" in
        flugzeit:name) echo "Drohnen Flugzeit Kalkulation" ;; flugzeit:repo) echo drohnen-flugzeit-kalkulation ;; flugzeit:port) echo 5080 ;; flugzeit:text) echo "Wann muss die Drohne umkehren?" ;;
        drift:name) echo "Gewässer-Drift" ;; drift:repo) echo gewaesser-drift ;; drift:port) echo 5090 ;; drift:text) echo "Wo treibt jemand im Wasser? (Ostfriesland)" ;;
        abgesucht:name) echo "Abgesucht-Karte" ;; abgesucht:repo) echo abgesucht-karte ;; abgesucht:port) echo 5100 ;; abgesucht:text) echo "Was haben die Kameras schon gesehen?" ;;
        landsuche:name) echo "Land-Suche" ;; landsuche:repo) echo land-suche ;; landsuche:port) echo 5110 ;; landsuche:text) echo "Wo wird an Land gesucht, welche Busse und Bahnen?" ;;
        *) return 1 ;;
    esac
}

say() { echo "$*"; }
fail() { echo "FEHLER: $*" >&2; exit 1; }
need_root() { [ "$(id -u)" = 0 ] || fail "Bitte mit sudo starten: sudo $0 $*"; }
is_program() { local id; for id in "${PROGRAMS[@]}"; do [ "$id" = "$1" ] && return 0; done; return 1; }
is_installed() { [ -d "/opt/$1" ] && [ -f "/etc/systemd/system/$1.service" ]; }
channel() { [ "$(cat "$CONFIG/kanal" 2>/dev/null || true)" = stabil ] && echo stabil || echo beta; }

port_of() {
    local port
    port=$(sed -nE 's/^Urls=.*:([0-9]+).*/\1/p' "/etc/default/$1" 2>/dev/null | tail -1 || true)
    echo "${port:-$(info "$1" port)}"
}

# Ältere Pakete haben keine Datei VERSION, dann sagt es das laufende Programm
installed_version() {
    if [ -s "/opt/$1/VERSION" ]; then head -c 40 "/opt/$1/VERSION" | tr -cd '0-9A-Za-z.-'
    else { curl -sf -m 5 "http://localhost:$(port_of "$1")/api/session" || true; } | jq -r '.version // empty' 2>/dev/null | tr -cd '0-9A-Za-z.-' || true; fi
}

# 0.3.0-beta.2 kommt nach 0.3.0-beta.1 und vor 0.3.0
is_newer() { local tilde="~"; [ -z "$2" ] || dpkg --compare-versions "${1/-/$tilde}" gt "${2/-/$tilde}"; }

architecture() { # nicht uname: Ein 32-Bit-System kann auf einem 64-Bit-Kern laufen
    local name
    name=$(dpkg --print-architecture 2>/dev/null || echo unbekannt)
    case "$name" in
        arm64) echo linux-arm64 ;; amd64) echo linux-x64 ;;
        *) fail "Dieses System ($name) wird nicht unterstützt. Auf dem Raspberry Pi braucht es das 64-Bit-System." ;;
    esac
}

tools() {
    local missing=() tool
    for tool in curl jq tar sha256sum; do command -v "$tool" >/dev/null || missing+=("$tool"); done
    # .NET braucht OpenSSL
    ldconfig -p | grep -q 'libssl\.so' || missing+=(openssl)
    [ ${#missing[@]} = 0 ] && return 0
    command -v apt-get >/dev/null || fail "Es fehlen: ${missing[*]}. Bitte von Hand installieren."
    say "Benötigte Werkzeuge werden installiert: ${missing[*]}"
    apt-get update -qq >/dev/null || true
    DEBIAN_FRONTEND=noninteractive apt-get install -y -qq curl jq tar coreutils ca-certificates openssl >/dev/null || fail "Die Werkzeuge ließen sich nicht installieren."
}

# ---- GitHub ----
# Der Zugangsschlüssel steht in einer Datei und nie in einer Befehlszeile, die andere sehen können
token() { if [ -n "${DP_TOKEN:-}" ]; then echo "$DP_TOKEN"; else cat "$CONFIG/token" 2>/dev/null || true; fi; }

# Rückgabe: 1 keine Verbindung, 3 kein Zugang (oder das Repository gibt es nicht), 4 zu viele Anfragen
github() { # Adresse, Ziel, höchstens so viele Sekunden, Art der Antwort
    local key code
    key=$(token)
    if [ -n "$key" ]; then
        code=$(curl -sSL --retry 3 --connect-timeout 15 -m "$3" -H "X-GitHub-Api-Version: 2022-11-28" -H "Accept: $4" -K <(printf 'header = "Authorization: Bearer %s"\n' "$key") -o "$2" -w '%{http_code}' "$1" 2>/dev/null) || return 1
        # Ein abgelaufener Schlüssel darf den Weg zu öffentlichen Repositories nicht versperren
        if [ "$code" != 401 ] && [ "$code" != 404 ]; then answer "$code"; return; fi
    fi
    code=$(curl -sSL --retry 3 --connect-timeout 15 -m "$3" -H "X-GitHub-Api-Version: 2022-11-28" -H "Accept: $4" -o "$2" -w '%{http_code}' "$1" 2>/dev/null) || return 1
    answer "$code"
}
answer() { case "$1" in 200) return 0 ;; 401 | 404) return 3 ;; 403 | 429) return 4 ;; *) return 1 ;; esac; }

# Neueste Version dieses Kanals als JSON. Entwürfe zählen nie, Betas nur im Kanal beta. Rückgabe 2: Es gibt keine
newest_release() { # Repository
    local all best="" version file code=0
    file=$(mktemp) || return 1
    github "$API/repos/$OWNER/$1/releases?per_page=50" "$file" 60 "application/vnd.github+json" || code=$?
    all=$(cat "$file")
    rm -f "$file"
    [ $code = 0 ] || return $code
    jq -e 'type == "array"' <<<"$all" >/dev/null 2>&1 || return 1
    while read -r version; do
        [[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.]+)?$ ]] || continue
        if is_newer "$version" "$best"; then best=$version; fi
    done < <(jq -r --arg channel "$(channel)" '.[] | select(.draft | not) | select($channel == "beta" or (.prerelease | not)) | .tag_name' <<<"$all")
    [ -n "$best" ] || return 2
    jq -c --arg tag "$best" 'first(.[] | select(.tag_name == $tag))' <<<"$all"
}

download() { # Release als JSON, Dateiname, Ziel
    local url
    url=$(jq -r --arg name "$2" '.assets[] | select(.name == $name) | .url' <<<"$1")
    [ -n "$url" ] || return 1
    github "$url" "$3" 1800 "application/octet-stream"
}

# ---- Stand für die Seite des Programms ----
# Der Ordner gehört root: Das Programm darf nur lesen
status() { # Programm, Zustand, Text, Release als JSON (oder leer)
    local release=${4:-}
    mkdir -p "$STATE/status"
    [ -n "$release" ] || release=$(jq -c '.release // {}' "$STATE/status/$1.json" 2>/dev/null || true)
    [ -n "$release" ] || release='{}'
    if jq -n --arg installed "$(installed_version "$1")" --arg state "$2" --arg message "$3" --arg channel "$(channel)" --argjson release "$release" \
        '{installed: $installed, state: $state, message: $message, channel: $channel, changedAt: now, available: ($release.tag_name // null), notes: (($release.body // "")[0:3000]), url: ($release.html_url // null), release: {tag_name: $release.tag_name, body: (($release.body // "")[0:3000]), html_url: $release.html_url}}' \
        > "$STATE/status/$1.json.neu" && [ -s "$STATE/status/$1.json.neu" ]; then
        chmod 644 "$STATE/status/$1.json.neu"
        mv "$STATE/status/$1.json.neu" "$STATE/status/$1.json"
    else rm -f "$STATE/status/$1.json.neu"; fi # Platte voll: lieber der alte Stand als keiner
}

why() { # Rückgabewert von newest_release
    case "$1" in
        2) echo "Es gibt noch keine Version$([ "$(channel)" = stabil ] && echo " ohne Beta")." ;;
        3) if [ -n "$(token)" ]; then echo "GitHub lässt den Zugang nicht zu. Ist der Schlüssel abgelaufen?"; else echo "GitHub lässt den Zugang nicht zu. Solange die Programme nicht öffentlich sind, fehlt der Zugangsschlüssel."; fi ;;
        4) echo "GitHub nimmt gerade keine weiteren Anfragen an. Versuche es in einer Stunde noch einmal." ;;
        *) echo "GitHub ist nicht erreichbar." ;;
    esac
}

check() { # Programm
    local release code=0
    release=$(newest_release "$(info "$1" repo)") || code=$?
    if [ $code != 0 ]; then status "$1" ready "$(why $code)"; return 1; fi
    status "$1" ready "" "$release"
}

# ---- Installieren und aktualisieren ----
# Im Fahrzeug geht der Strom aus, wann er will. Darum liegt immer eine vollständige Version auf der Platte: Die neue wird daneben fertig
# ausgepackt und erst dann durch Umbenennen getauscht. Ein Merkzettel sagt, dass etwas angefangen ist. Liegt er nach dem Start noch da,
# bringt "reparieren" die vorige Version mit ihren Daten zurück.
WORK=""
cleanup() { [ -z "$WORK" ] || rm -rf "$WORK"; WORK=""; }
trap cleanup EXIT

note() { # Programm, Name, Wert
    mkdir -p "$STATE/laufend"
    { grep -v "^$2=" "$STATE/laufend/$1" 2>/dev/null || true; echo "$2=$3"; } > "$STATE/laufend/$1.neu" && mv "$STATE/laufend/$1.neu" "$STATE/laufend/$1" && sync -f "$STATE/laufend"
}
noted() { sed -n "s/^$2=//p" "$STATE/laufend/$1" 2>/dev/null | tail -1; }

backup() { # Programm, Version. Ohne Fahrplan und andere Daten, die sich wieder laden lassen
    local file
    mkdir -p "$STATE/sicherung"
    chmod 700 "$STATE/sicherung"
    file="$STATE/sicherung/$1-${2:-unbekannt}-$(date +%Y%m%d-%H%M%S).tar.gz"
    if ! tar -C /var/lib --exclude="$1/fahrplan*" --exclude="$1/update-wunsch*" -czf "$file.neu" "$1" || ! tar -tzf "$file.neu" >/dev/null; then rm -f "$file.neu"; return 1; fi
    chmod 600 "$file.neu"
    mv "$file.neu" "$file"
    sync -f "$file"
    # Diese und die zwei neuesten anderen bleiben, auch wenn die Uhr einmal falsch ging
    find "$STATE/sicherung" -maxdepth 1 -name "$1-*.tar.gz" ! -path "$file" -printf '%T@ %p\n' | sort -rn | tail -n +3 | cut -d' ' -f2- | xargs -r -d '\n' rm -f
    echo "$file"
}

# Nach mehreren Starts kurz hintereinander weigert sich systemd sonst
restart() { systemctl reset-failed "$1" 2>/dev/null || true; systemctl restart "$1"; }

is_running() { # Programm: antwortet es innerhalb einer Minute?
    local _
    for _ in $(seq 60); do
        curl -sf -m 3 "http://localhost:$(port_of "$1")/api/session" >/dev/null 2>&1 && return 0
        sleep 1
    done
    return 1
}

# Läuft gerade ein Flug oder eine Suche? Das Programm selbst weiß es. Ältere kennen die Frage nicht
is_busy() { curl -sf -m 5 "http://localhost:$(port_of "$1")/api/beschaeftigt" 2>/dev/null | jq -r '.busy // empty' 2>/dev/null || true; }

# Stellt die Daten aus der Sicherung wieder her, auch wenn mittendrin der Strom ausfällt
restore_data() { # Programm, Sicherung
    local id=$1 data=/var/lib/$1
    if [ "$(noted "$id" daten)" != bereit ]; then
        rm -rf "$data.wieder"
        mkdir -p "$data.wieder"
        if ! tar -C "$data.wieder" --strip-components=1 -xzf "$2"; then rm -rf "$data.wieder"; return 1; fi
        chown --reference="$data" "$data.wieder" 2>/dev/null || chown "$id:$id" "$data.wieder"
        chmod 700 "$data.wieder"
        sync -f "$data.wieder"
        note "$id" daten bereit
    fi
    if [ -d "$data.wieder" ]; then
        if [ ! -d "$data.kaputt" ] && [ -d "$data" ]; then mv "$data" "$data.kaputt"; fi
        mv "$data.wieder" "$data"
    fi
    if [ -d "$data.kaputt" ]; then
        # Lief das Programm nach einem ersten Versuch weiter, steht darin vielleicht etwas Neues: Dann bleibt der Ordner liegen
        if [ "$(noted "$id" versuch)" = ja ]; then mv "$data.kaputt" "$data.vor-$(date +%Y%m%d-%H%M%S)"; sync -f "$data"; return 0; fi
        find "$data.kaputt" -mindepth 1 -maxdepth 1 -type f -name 'fahrplan-*.bin' -exec mv -n -t "$data" {} + || true
        rm -rf "$data.kaputt"
    fi
    sync -f "$data"
}

# Zurück zur vorigen Version. Jeder Schritt darf auch ein zweites Mal kommen
undo() { # Programm
    local id=$1 good=0
    systemctl stop "$id" 2>/dev/null || true
    if [ -d "/opt/$id.alt" ]; then
        # Hat die neue Version nie laufen können, sind die Daten ohnehin die alten. Zuerst merken, dann tauschen
        if [ -n "$(noted "$id" sicherung)" ] && [ "$(noted "$id" gestartet)" = ja ]; then note "$id" zurueck ja; fi
        rm -rf "/opt/$id"
        mv "/opt/$id.alt" "/opt/$id"
    fi
    if [ -f "/opt/$id/dienst.alt" ]; then install -m 644 "/opt/$id/dienst.alt" "/etc/systemd/system/$id.service"; fi
    if [ "$(noted "$id" zurueck)" = ja ]; then restore_data "$id" "$(noted "$id" sicherung)" || good=1; fi
    rm -rf "/opt/$id.neu"
    systemctl daemon-reload
    sync -f /opt
    if [ $good = 0 ]; then rm -f "$STATE/laufend/$id"; sync -f "$STATE/laufend"; fi
    return $good
}

# Nach einem Stromausfall: Was angefangen war, wird zurückgenommen. Danach ist nichts Halbes mehr da
repair() {
    local file id
    for file in "$STATE"/laufend/*; do
        id=${file##*/}
        is_program "$id" || continue
        if undo "$id"; then
            say "$(info "$id" name): Ein unterbrochenes Update ist zurückgenommen."
            status "$id" failed "Das letzte Update wurde unterbrochen. Die vorige Version läuft weiter, die Daten sind unverändert."
        else
            say "$(info "$id" name): Die Daten ließen sich nicht wiederherstellen. Sicherung: $(noted "$id" sicherung)" >&2
            note "$id" versuch ja || true
        fi
        systemctl reset-failed "$id" 2>/dev/null || true
        systemctl start --no-block "$id" 2>/dev/null || true
    done
    rm -rf "$STATE"/laden.* "$STATE"/sicherung/*.neu "$STATE"/laufend/*.neu
    for id in "${PROGRAMS[@]}"; do if [ ! -e "$STATE/laufend/$id" ]; then rm -rf "/opt/$id.neu" "/opt/$id.alt"; fi; done
}

install_program() { # Programm
    local id=$1 name release version old="" target file saved busy code=0 isUpdate=0 good=0
    name=$(info "$id" name)
    if is_installed "$id"; then isUpdate=1; old=$(installed_version "$id"); fi
    release=$(newest_release "$(info "$id" repo)") || code=$?
    if [ $code != 0 ]; then
        say "$name: $(why $code)"
        if [ $isUpdate = 1 ]; then status "$id" ready "$(why $code)"; fi
        return 1
    fi
    version=$(jq -r .tag_name <<<"$release")
    if [ $isUpdate = 1 ] && ! is_newer "$version" "$old"; then
        say "$name ist aktuell ($old)."
        status "$id" ready "" "$release"
        return 0
    fi

    say "$name $version wird geladen..."
    if [ $isUpdate = 1 ]; then status "$id" running "Version $version wird geladen." "$release"; fi
    target=$(architecture)
    file="$id-$version-$target.tar.gz"
    WORK=$(mktemp -d "$STATE/laden.XXXXXX")
    if ! download "$release" "$file" "$WORK/$file" || ! download "$release" SHA256SUMS.txt "$WORK/SHA256SUMS.txt"; then
        problem "$id" "Das Paket $file ließ sich nicht laden. Es ist nichts geändert."
        return 1
    fi
    # Nur ein vollständiges und unverändertes Paket wird ausgepackt
    if ! (cd "$WORK" && awk -v file="$file" '$2 == file || $2 == "*" file' SHA256SUMS.txt > summe && [ "$(wc -l < summe)" = 1 ] && sha256sum -c --status summe); then
        problem "$id" "Das geladene Paket ist beschädigt. Es ist nichts geändert."
        return 1
    fi
    if ! tar -C "$WORK" --no-same-owner -xzf "$WORK/$file" || ! prepare "$id" "$WORK/$id-$version-$target"; then
        rm -rf "/opt/$id.neu"
        problem "$id" "Das Paket ließ sich nicht auspacken. Ist der Speicher voll? Es ist nichts geändert."
        return 1
    fi

    # Das Laden kann dauern: Erst jetzt zählt, ob gerade jemand das Programm braucht
    if [ $isUpdate = 1 ] && [ -z "${DP_TROTZDEM:-}" ]; then
        busy=$(is_busy "$id")
        if [ -n "$busy" ]; then
            rm -rf "/opt/$id.neu"
            problem "$id" "$busy"
            say "Trotzdem: drohnen-programme aktualisieren $id --trotzdem" >&2
            return 1
        fi
    fi

    # Ab hier wird zu Ende gebracht oder zurückgenommen, auch wenn das Fenster zugeht
    trap '' HUP INT TERM
    if [ $isUpdate = 1 ]; then status "$id" running "Version $version wird installiert."; fi
    if swap "$id" "$old" $isUpdate && is_running "$id"; then
        rm -f "$STATE/laufend/$id"
        sync -f "$STATE"
        rm -rf "/opt/$id.alt"
        status "$id" "done" "Version $version ist installiert." "$release"
        say "$name $version läuft: http://$(hostname -I | cut -d' ' -f1):$(port_of "$id")"
    elif [ $isUpdate = 0 ]; then
        good=1
        say "$name startet nicht. Einzelheiten: sudo journalctl -u $id -n 50" >&2
        rm -f "$STATE/laufend/$id"
    else
        good=1
        saved=$(noted "$id" sicherung)
        if [ -z "$saved" ]; then # noch vor dem Tausch
            undo "$id" || true
            restart "$id" || true
            problem "$id" "Die Sicherung ließ sich nicht anlegen. Ist der Speicher voll? Es ist nichts geändert."
        elif ! undo "$id"; then
            problem "$id" "Version $version startet nicht, und die Daten ließen sich nicht zurückholen. Die Sicherung liegt in $saved"
        else
            restart "$id" || true
            if is_running "$id"; then problem "$id" "Version $version startet nicht. Die vorige Version läuft wieder, die Daten sind unverändert."
            else problem "$id" "Weder die neue noch die vorige Version startet. Einzelheiten: sudo journalctl -u $id -n 50. Sicherung: $saved"; fi
        fi
    fi
    cleanup
    trap - HUP INT TERM
    return $good
}

prepare() { # Programm, ausgepacktes Paket: alles fertig nach /opt/<Programm>.neu
    local id=$1 from=$2
    [ -f "$from/$id.service" ] && [ -f "$from/install.sh" ] || return 1
    rm -rf "/opt/$id.neu"
    cp -r "$from" "/opt/$id.neu" || return 1
    rm -f "/opt/$id.neu/install.sh" "/opt/$id.neu/LIESMICH.txt"
    chown -R root:root "/opt/$id.neu"
    chmod -R go-w,a+rX "/opt/$id.neu"
    id "$id" >/dev/null 2>&1 || useradd --system --user-group --home-dir "/var/lib/$id" --no-create-home --shell /usr/sbin/nologin "$id" || return 1
    if [ ! -d "/var/lib/$id" ]; then install -d -o "$id" -g "$id" -m 700 "/var/lib/$id" || return 1; fi
    sync -f /opt
}

swap() { # Programm, bisherige Version, 1: es gibt eine
    local id=$1 saved
    note "$id" von "${2:-unbekannt}" || return 1
    if [ "$3" = 1 ]; then
        systemctl stop "$id" 2>/dev/null || true
        saved=$(backup "$id" "$2") || return 1
        cp "/etc/systemd/system/$id.service" "/opt/$id/dienst.alt" || return 1
        note "$id" sicherung "$saved" || return 1
        rm -rf "/opt/$id.alt"
        mv "/opt/$id" "/opt/$id.alt" || return 1
    else rm -rf "/opt/$id"; fi
    mv "/opt/$id.neu" "/opt/$id" || return 1
    install -m 644 "/opt/$id/$id.service" "/etc/systemd/system/$id.service" || return 1
    note "$id" gestartet ja || return 1
    systemctl daemon-reload
    systemctl enable --quiet "$id" || return 1
    restart "$id"
}

problem() { # Programm, Text
    say "$(info "$1" name): $2" >&2
    if is_installed "$1"; then status "$1" failed "$2"; fi
    cleanup
}

remove_program() {
    local id=$1
    is_installed "$id" || { say "$(info "$id" name) ist nicht installiert."; return 0; }
    systemctl disable --now "$id-wunsch.path" 2>/dev/null || true
    systemctl disable --now "$id" 2>/dev/null || true
    rm -rf "/opt/$id" "/etc/systemd/system/$id.service" "/etc/systemd/system/$id-wunsch.path" "$STATE/status/$id.json"
    systemctl daemon-reload
    say "$(info "$id" name) ist entfernt. Einstellungen und Daten liegen noch in /var/lib/$id, Sicherungen in $STATE/sicherung."
}

# ---- Tägliche Suche und der Knopf auf der Seite ----
integrate() {
    local id
    mkdir -p "$CONFIG" "$STATE/status"
    # Aus einer Leitung (curl | bash) gibt es keine Datei, die sich kopieren ließe
    # Eine alte Datei aus dem Download-Ordner darf eine neuere nicht ersetzen
    if [ -f "${BASH_SOURCE[0]:-}" ] && ! [ "${BASH_SOURCE[0]}" -ef "$COMMAND" ] && { [ ! -x "$COMMAND" ] || ! is_newer "$("$COMMAND" --version 2>/dev/null)" "$SCRIPT_VERSION"; }; then install -m 755 "${BASH_SOURCE[0]}" "$COMMAND"; fi
    [ -x "$COMMAND" ] || fail "Bitte das Skript zuerst als Datei speichern und dann starten."
    cat > /etc/systemd/system/drohnen-programme-suchen.service <<UNIT
[Unit]
Description=Drohnen-Programme: nach neuen Versionen suchen
Wants=network-online.target
After=network-online.target

[Service]
Type=oneshot
ExecStart=$COMMAND suchen
UNIT
    cat > /etc/systemd/system/drohnen-programme-suchen.timer <<UNIT
[Unit]
Description=Drohnen-Programme: täglich nach neuen Versionen suchen

[Timer]
OnBootSec=5min
OnUnitActiveSec=1d
RandomizedDelaySec=10min

[Install]
WantedBy=timers.target
UNIT
    cat > /etc/systemd/system/drohnen-programme-wunsch@.service <<UNIT
[Unit]
Description=Drohnen-Programme: Wunsch von der Seite (%i)

[Service]
Type=oneshot
ExecStart=$COMMAND wunsch %i
UNIT
    cat > /etc/systemd/system/drohnen-programme-reparieren.service <<UNIT
[Unit]
Description=Drohnen-Programme: unterbrochenes Update zurücknehmen
Before=${PROGRAMS[*]/%/.service}
ConditionDirectoryNotEmpty=$STATE/laufend

[Service]
Type=oneshot
ExecStart=$COMMAND reparieren

[Install]
WantedBy=multi-user.target
UNIT
    for id in "${PROGRAMS[@]}"; do
        is_installed "$id" || continue
        cat > "/etc/systemd/system/$id-wunsch.path" <<UNIT
[Unit]
Description=Drohnen-Programme: Knopf auf der Seite ($id)

[Path]
PathExists=/var/lib/$id/update-wunsch
Unit=drohnen-programme-wunsch@$id.service

[Install]
WantedBy=multi-user.target
UNIT
    done
    systemctl daemon-reload
    systemctl enable --quiet drohnen-programme-reparieren.service
    systemctl enable --quiet --now drohnen-programme-suchen.timer
    for id in "${PROGRAMS[@]}"; do if is_installed "$id"; then systemctl enable --quiet --now "$id-wunsch.path"; fi; done
}

# Den Ordner darf das Programm beschreiben, darum zählt nur ein bekanntes Wort in einer einfachen Datei
wish() { # Programm
    local file="/var/lib/$1/update-wunsch" word=""
    # Einer von gestern gilt nicht mehr: Der Rechner war aus, und jetzt läuft vielleicht ein Einsatz
    if [ -f "$file" ] && [ ! -L "$file" ] && [ -n "$(find "$file" -maxdepth 0 -mmin -10)" ]; then word=$(timeout 5 head -c 20 "$file" | tr -cd '[:lower:]' || true); fi
    rm -rf "$file"
    is_installed "$1" || return 0
    case "$word" in
        aktualisieren) install_program "$1" ;;
        suchen) check "$1" ;;
        *) say "Kein gültiger Wunsch" ;;
    esac
}

update_self() {
    local release version file
    release=$(newest_release drohnen-programme 2>/dev/null) || return 0
    version=$(jq -r .tag_name <<<"$release")
    is_newer "$version" "$SCRIPT_VERSION" || return 0
    WORK=$(mktemp -d "$STATE/laden.XXXXXX")
    file=drohnen-programme.sh
    if download "$release" "$file" "$WORK/$file" && download "$release" SHA256SUMS.txt "$WORK/SHA256SUMS.txt" \
        && (cd "$WORK" && awk -v file="$file" '$2 == file || $2 == "*" file' SHA256SUMS.txt > summe && [ "$(wc -l < summe)" = 1 ] && sha256sum -c --status summe) && bash -n "$WORK/$file"; then
        install -m 755 "$WORK/$file" "$COMMAND.neu"
        mv "$COMMAND.neu" "$COMMAND"
        cleanup
        say "Das Installationsprogramm ist jetzt Version $version."
        exec 9>&- # die Sperre nimmt sich der neue Aufruf selbst
        DP_FRESH=1 exec "$COMMAND" "$@"
    fi
    cleanup
}

# ---- Menü ----
ask_token() {
    local token
    say "Solange die Programme noch nicht öffentlich sind, braucht es einen Zugangsschlüssel von GitHub"
    say "(github.com, Settings, Developer settings, Fine-grained tokens, nur Leserecht „Contents“)."
    read -rsp "Schlüssel eingeben (leer: keinen): " token < /dev/tty
    echo
    save_token "$token"
}
save_token() {
    mkdir -p "$CONFIG"
    if [ -z "$1" ]; then rm -f "$CONFIG/token"; say "Es ist kein Schlüssel mehr gespeichert."; return; fi
    (umask 077; printf '%s' "$1" > "$CONFIG/token")
    say "Schlüssel gespeichert, nur root kann ihn lesen."
}

access() { local code=0; newest_release "$(info flugzeit repo)" >/dev/null || code=$?; [ $code != 2 ] || code=0; return $code; }

menu() {
    local choices=() id text chosen
    [ -r /dev/tty ] || fail "Ohne Bildschirm geht nur: drohnen-programme installieren <Programme>"
    local code=0
    access || code=$?
    # Nur wenn wirklich der Zugang fehlt: Ohne Netz bleibt der gespeicherte Schlüssel, wie er ist
    if [ $code = 3 ]; then
        ask_token
        code=0
        access || code=$?
    fi
    [ $code = 0 ] || fail "$(why $code)"
    # In einem schmalen Fenster wären die Kästchen nicht zu sehen
    local width
    width=$(tput cols < /dev/tty 2>/dev/null || echo 80)
    for id in "${PROGRAMS[@]}"; do
        text=$(info "$id" name)
        if [ "$width" -ge 100 ]; then text="$text: $(info "$id" text)"; fi
        if is_installed "$id"; then choices+=("$id" "$text [$(installed_version "$id")]" ON); else choices+=("$id" "$text" OFF); fi
    done
    if command -v whiptail >/dev/null && [ "$width" -ge 64 ]; then
        chosen=$(whiptail --title "Drohnen-Programme" --checklist "Welche Programme sollen auf diesem Rechner laufen?\nLeertaste wählt aus, Tabulator und Eingabe bestätigen.\nInstallierte werden aktualisiert, abgewählte bleiben, wie sie sind." 18 $((width >= 100 ? 96 : width - 4)) 4 "${choices[@]}" 3>&1 1>&2 2>&3 < /dev/tty) || { say "Abgebrochen, es ist nichts geändert."; exit 0; }
        chosen=${chosen//\"/}
    else
        local i
        for ((i = 0; i < ${#choices[@]}; i += 3)); do say "  $((i / 3 + 1))  ${choices[i + 1]}"; done
        read -rp "Nummern mit Leerzeichen (leer: abbrechen): " text < /dev/tty
        chosen=""
        for i in $text; do [[ $i =~ ^[1-4]$ ]] && chosen+=" ${PROGRAMS[i - 1]}"; done
    fi
    [ -n "${chosen// /}" ] || { say "Nichts gewählt, es ist nichts geändert."; exit 0; }
    # shellcheck disable=SC2086 # mehrere Wörter
    install_all $chosen
}

install_all() {
    local id bad=0
    for id in "$@"; do is_program "$id" || fail "„$id“ gibt es nicht. Bekannt sind: ${PROGRAMS[*]}"; done
    mkdir -p "$STATE"
    # Ein Fehler bei einem Programm hält die anderen nicht auf
    for id in "$@"; do install_program "$id" || bad=1; done
    integrate
    for id in "$@"; do if is_installed "$id"; then
        [ -s "$STATE/status/$id.json" ] || status "$id" ready ""
    fi; done
    if [ $bad = 0 ]; then say "Fertig. Im Browser öffnen, ein Passwort festlegen und unter „Einstellungen“ UAV-BOS eintragen."
    else say "Nicht alles hat geklappt, siehe oben."; return 1; fi
}

overview() {
    local id
    say "Installationsprogramm $SCRIPT_VERSION, Kanal: $(channel)"
    for id in "${PROGRAMS[@]}"; do
        if is_installed "$id"; then
            printf '  %-10s %-30s %-14s %s\n' "$id" "$(info "$id" name)" "$(installed_version "$id")" "http://$(hostname -I | cut -d' ' -f1):$(port_of "$id") ($(systemctl is-active "$id" || true))"
        else printf '  %-10s %-30s nicht installiert\n' "$id" "$(info "$id" name)"; fi
    done
}

help() {
    cat <<TEXT
Drohnen-Programme $SCRIPT_VERSION

  sudo drohnen-programme                          Menü: Programme auswählen
  sudo drohnen-programme installieren <Programme> flugzeit drift abgesucht landsuche
  sudo drohnen-programme aktualisieren [Programme] ohne Angabe alle installierten,
                                                  mit --trotzdem auch während einer Suche oder eines Fluges
  sudo drohnen-programme suchen                   nur nach neuen Versionen sehen
  sudo drohnen-programme entfernen <Programme>    Einstellungen und Daten bleiben
  sudo drohnen-programme kanal beta|stabil        Betas mitnehmen oder nicht
  sudo drohnen-programme schluessel               Zugang zu nicht öffentlichen Repositories
  drohnen-programme liste                         was ist installiert?

Vor jedem Update werden die Daten gesichert ($STATE/sicherung, die letzten drei).
Startet die neue Version nicht oder fällt der Strom aus, läuft die vorige mit ihren Daten weiter.
TEXT
}

one_at_a_time() {
    mkdir -p /run/lock
    exec 9> /run/lock/drohnen-programme.lock
    flock -w 600 9 || fail "Es läuft schon eine Installation."
    repair
}

main() {
    local id word=${1:-menue}
    [ $# = 0 ] || shift
    case "$word" in
        --hilfe | -h | --help | hilfe) help; return ;;
        --version) echo "$SCRIPT_VERSION"; return ;;
        liste) overview; return ;;
    esac
    need_root "$word" "$@"
    local rest=()
    for id in "$@"; do if [ "$id" = --trotzdem ]; then export DP_TROTZDEM=1; else rest+=("$id"); fi; done
    set -- "${rest[@]}"
    command -v systemctl >/dev/null || fail "Dieses System hat kein systemd."
    # Beim Einschalten, vor den Programmen und ohne Netz
    if [ "$word" = reparieren ]; then repair; return; fi
    tools
    mkdir -p "$STATE"
    case "$word" in
        menue)
            one_at_a_time
            [ -n "${DP_FRESH:-}" ] || update_self menue
            menu ;;
        installieren) [ $# -gt 0 ] || fail "Welche Programme? ${PROGRAMS[*]}"; one_at_a_time; install_all "$@" ;;
        aktualisieren)
            one_at_a_time
            [ -n "${DP_FRESH:-}" ] || update_self aktualisieren "$@"
            if [ $# = 0 ]; then
                local all=()
                for id in "${PROGRAMS[@]}"; do if is_installed "$id"; then all+=("$id"); fi; done
                [ ${#all[@]} -gt 0 ] || fail "Es ist noch nichts installiert."
                set -- "${all[@]}"
            fi
            install_all "$@" ;;
        suchen)
            one_at_a_time
            local bad=0
            for id in "${PROGRAMS[@]}"; do if is_installed "$id"; then check "$id" || bad=1; fi; done
            if [ $bad != 0 ]; then say "Nicht überall ließ sich nachsehen."; fi ;;
        wunsch) is_program "${1:-}" || fail "Unbekanntes Programm"; one_at_a_time; wish "$1" ;;
        entfernen)
            [ $# -gt 0 ] || fail "Welche Programme?"
            for id in "$@"; do is_program "$id" || fail "„$id“ gibt es nicht."; done
            one_at_a_time
            for id in "$@"; do remove_program "$id"; done ;;
        kanal)
            case "${1:-}" in beta | stabil) mkdir -p "$CONFIG"; echo "$1" > "$CONFIG/kanal"; say "Kanal: $1" ;; *) fail "beta oder stabil?" ;; esac ;;
        schluessel) if [ -r /dev/tty ] && [ -t 0 ]; then ask_token; else save_token "$(head -c 300 | tr -d '[:space:]')"; fi ;;
        *) help; return 1 ;;
    esac
}

# Erst wenn alles gelesen ist: Ein halb geladenes Skript tut nichts
main "$@"
