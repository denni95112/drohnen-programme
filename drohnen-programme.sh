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
COMMAND=/usr/local/sbin/drohnen-programme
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
is_installed() { [ -x "/opt/$1" ] && [ -f "/etc/systemd/system/$1.service" ]; }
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

architecture() {
    case "$(uname -m)" in
        aarch64) echo linux-arm64 ;; x86_64) echo linux-x64 ;;
        *) fail "Dieser Rechner ($(uname -m)) wird nicht unterstützt. Auf dem Raspberry Pi braucht es das 64-Bit-System." ;;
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
github() { # Adresse, weitere Angaben für curl
    local address=$1 token
    shift
    token=${DP_TOKEN:-$(cat "$CONFIG/token" 2>/dev/null || true)}
    if [ -n "$token" ]; then
        curl -sSfL --retry 3 --connect-timeout 15 -H "X-GitHub-Api-Version: 2022-11-28" -K <(printf 'header = "Authorization: Bearer %s"\n' "$token") "$@" "$address"
    else
        curl -sSfL --retry 3 --connect-timeout 15 -H "X-GitHub-Api-Version: 2022-11-28" "$@" "$address"
    fi
}

# Neueste Version dieses Kanals als JSON. Entwürfe zählen nie, Betas nur im Kanal beta
newest_release() { # Repository
    local all best="" version
    all=$(github "$API/repos/$OWNER/$1/releases?per_page=50" -m 60 -H "Accept: application/vnd.github+json") || return 1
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
    github "$url" -m 1800 -H "Accept: application/octet-stream" -o "$3"
}

# ---- Stand für die Seite des Programms ----
# Der Ordner gehört root: Das Programm darf nur lesen
status() { # Programm, Zustand, Text, Release als JSON (oder leer)
    local release=${4:-}
    mkdir -p "$STATE/status"
    [ -n "$release" ] || release=$(jq -c '.release // {}' "$STATE/status/$1.json" 2>/dev/null || echo '{}')
    jq -n --arg installed "$(installed_version "$1")" --arg state "$2" --arg message "$3" --arg channel "$(channel)" --argjson release "$release" \
        '{installed: $installed, state: $state, message: $message, channel: $channel, changedAt: now, available: ($release.tag_name // null), notes: (($release.body // "")[0:3000]), url: ($release.html_url // null), release: {tag_name: $release.tag_name, body: (($release.body // "")[0:3000]), html_url: $release.html_url}}' \
        > "$STATE/status/$1.json.neu"
    chmod 644 "$STATE/status/$1.json.neu"
    mv "$STATE/status/$1.json.neu" "$STATE/status/$1.json"
}

why() { # Rückgabewert von newest_release
    if [ "$1" = 2 ]; then echo "Es gibt noch keine Version$([ "$(channel)" = stabil ] && echo " ohne Beta")."
    else echo "GitHub ist nicht erreichbar, oder der Zugang fehlt."; fi
}

check() { # Programm
    local release code=0
    release=$(newest_release "$(info "$1" repo)" 2>/dev/null) || code=$?
    if [ $code != 0 ]; then status "$1" ready "$(why $code)"; return 1; fi
    status "$1" ready "" "$release"
}

# ---- Installieren und aktualisieren ----
WORK=""
cleanup() { [ -z "$WORK" ] || rm -rf "$WORK"; }
trap cleanup EXIT

backup() { # Programm, Version. Ohne Fahrplan und andere Daten, die sich wieder laden lassen
    mkdir -p "$STATE/sicherung"
    chmod 700 "$STATE/sicherung"
    local file
    file="$STATE/sicherung/$1-${2:-unbekannt}-$(date +%Y%m%d-%H%M%S).tar.gz"
    if ! tar -C /var/lib --exclude="$1/fahrplan*" --exclude="$1/update-wunsch" -czf "$file.neu" "$1"; then rm -f "$file.neu"; return 1; fi
    mv "$file.neu" "$file"
    chmod 600 "$file"
    # Die letzten drei bleiben
    find "$STATE/sicherung" -maxdepth 1 -name "$1-*.tar.gz" -printf '%T@ %p\n' | sort -rn | tail -n +4 | cut -d' ' -f2- | xargs -r -d '\n' rm -f
    echo "$file"
}

is_running() { # Programm: antwortet es innerhalb einer Minute?
    local i
    for i in $(seq 60); do
        curl -sf -m 3 "http://localhost:$(port_of "$1")/api/session" >/dev/null 2>&1 && return 0
        sleep 1
    done
    return 1
}

install_program() { # Programm, "neu": auch wenn dieselbe Version schon da ist
    local id=$1 name release version old target file saved="" code=0
    name=$(info "$id" name)
    old=""
    if is_installed "$id"; then old=$(installed_version "$id"); fi
    release=$(newest_release "$(info "$id" repo)") || code=$?
    if [ $code != 0 ]; then
        say "$name: $(why $code)"
        if is_installed "$id"; then status "$id" ready "$(why $code)"; fi
        return 1
    fi
    version=$(jq -r .tag_name <<<"$release")
    if is_installed "$id" && ! is_newer "$version" "$old" && [ "${2:-}" != neu ]; then
        say "$name ist aktuell ($old)."
        status "$id" ready "" "$release"
        return 0
    fi

    say "$name $version wird geladen..."
    if is_installed "$id"; then status "$id" running "Version $version wird geladen." "$release"; fi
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
    if ! tar -C "$WORK" --no-same-owner -xzf "$WORK/$file" || [ ! -x "$WORK/$id-$version-$target/install.sh" ]; then
        problem "$id" "Das Paket ließ sich nicht auspacken. Ist der Speicher voll? Es ist nichts geändert."
        return 1
    fi

    if is_installed "$id"; then
        status "$id" running "Version $version wird installiert."
        systemctl stop "$id" 2>/dev/null || true
        if ! saved=$(backup "$id" "$old"); then
            systemctl start "$id" || true
            problem "$id" "Die Sicherung ließ sich nicht anlegen. Ist der Speicher voll? Es ist nichts geändert."
            return 1
        fi
        rm -rf "/opt/$id.alt"
        if ! cp -a "/opt/$id" "/opt/$id.alt" || ! cp "/etc/systemd/system/$id.service" "/opt/$id.alt.service"; then
            rm -rf "/opt/$id.alt" "/opt/$id.alt.service"
            systemctl start "$id" || true
            problem "$id" "Die vorige Version ließ sich nicht aufheben. Ist der Speicher voll? Es ist nichts geändert."
            return 1
        fi
    fi
    if "$WORK/$id-$version-$target/install.sh" > "$WORK/protokoll" 2>&1 && is_running "$id"; then
        rm -rf "/opt/$id.alt" "/opt/$id.alt.service"
        status "$id" "done" "Version $version ist installiert." "$release"
        say "$name $version läuft: http://$(hostname -I | cut -d' ' -f1):$(port_of "$id")"
        cleanup
        return 0
    fi

    tail -5 "$WORK/protokoll" >&2 || true
    if [ -z "$saved" ]; then
        say "$name startet nicht. Einzelheiten: sudo journalctl -u $id -n 50"
        cleanup
        return 1
    fi
    # Zurück: altes Programm mit den Daten von vorher
    systemctl stop "$id" 2>/dev/null || true
    rm -rf "/opt/$id"
    mv "/opt/$id.alt" "/opt/$id"
    mv "/opt/$id.alt.service" "/etc/systemd/system/$id.service"
    find "/var/lib/$id" -mindepth 1 -maxdepth 1 ! -name 'fahrplan*' -exec rm -rf {} +
    tar -C /var/lib -xzf "$saved"
    systemctl daemon-reload
    systemctl restart "$id" || true
    if is_running "$id"; then problem "$id" "Version $version startet nicht. Die vorige Version läuft wieder, die Daten sind unverändert."
    else problem "$id" "Weder die neue noch die vorige Version startet. Einzelheiten: sudo journalctl -u $id -n 50. Sicherung: $saved"; fi
    return 1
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
    say "$(info "$id" name) ist entfernt. Einstellungen und Daten liegen noch in /var/lib/$id."
}

# ---- Tägliche Suche und der Knopf auf der Seite ----
integrate() {
    local id
    mkdir -p "$CONFIG" "$STATE/status"
    # Aus einer Leitung (curl | bash) gibt es keine Datei, die sich kopieren ließe
    if [ -f "${BASH_SOURCE[0]:-}" ] && ! [ "${BASH_SOURCE[0]}" -ef "$COMMAND" ]; then install -m 755 "${BASH_SOURCE[0]}" "$COMMAND"; fi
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
    systemctl enable --quiet --now drohnen-programme-suchen.timer
    for id in "${PROGRAMS[@]}"; do if is_installed "$id"; then systemctl enable --quiet --now "$id-wunsch.path"; fi; done
}

# Den Ordner darf das Programm beschreiben, darum zählt nur ein bekanntes Wort in einer einfachen Datei
wish() { # Programm
    local file="/var/lib/$1/update-wunsch" word=""
    if [ -f "$file" ] && [ ! -L "$file" ]; then word=$(timeout 5 head -c 20 "$file" | tr -cd '[:lower:]' || true); fi
    rm -rf "$file"
    is_installed "$1" || return 0
    case "$word" in
        aktualisieren) install_program "$1" ;;
        suchen) check "$1" ;;
        *) say "Unbekannter Wunsch" ;;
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
    if [ -z "$1" ]; then rm -f "$CONFIG/token"; say "Kein Schlüssel gespeichert."; return; fi
    (umask 077; printf '%s' "$1" > "$CONFIG/token")
    say "Schlüssel gespeichert, nur root kann ihn lesen."
}

can_reach() { local code=0; newest_release "$(info flugzeit repo)" >/dev/null 2>&1 || code=$?; [ $code != 1 ]; }

menu() {
    local choices=() id text chosen
    [ -r /dev/tty ] || fail "Ohne Bildschirm geht nur: drohnen-programme installieren <Programme>"
    if ! can_reach; then
        ask_token
        can_reach || fail "GitHub ist nicht erreichbar, oder der Schlüssel stimmt nicht."
    fi
    for id in "${PROGRAMS[@]}"; do
        text="$(info "$id" name): $(info "$id" text)"
        if is_installed "$id"; then choices+=("$id" "$text [$(installed_version "$id")]" ON); else choices+=("$id" "$text" OFF); fi
    done
    if command -v whiptail >/dev/null; then
        chosen=$(whiptail --title "Drohnen-Programme" --checklist "Welche Programme sollen auf diesem Rechner laufen?\nLeertaste wählt aus, Tabulator und Eingabe bestätigen.\nInstallierte werden aktualisiert, abgewählte bleiben, wie sie sind." 18 96 4 "${choices[@]}" 3>&1 1>&2 2>&3 < /dev/tty) || { say "Abgebrochen, es ist nichts geändert."; exit 0; }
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
  sudo drohnen-programme aktualisieren [Programme] ohne Angabe alle installierten
  sudo drohnen-programme suchen                   nur nach neuen Versionen sehen
  sudo drohnen-programme entfernen <Programme>    Einstellungen und Daten bleiben
  sudo drohnen-programme kanal beta|stabil        Betas mitnehmen oder nicht
  sudo drohnen-programme schluessel               Zugang zu nicht öffentlichen Repositories
  drohnen-programme liste                         was ist installiert?

Vor jedem Update werden die Daten gesichert ($STATE/sicherung, die letzten drei).
Startet die neue Version nicht, läuft die vorige mit ihren Daten weiter.
TEXT
}

one_at_a_time() {
    mkdir -p /run/lock
    exec 9> /run/lock/drohnen-programme.lock
    flock -w 600 9 || fail "Es läuft schon eine Installation."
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
    command -v systemctl >/dev/null || fail "Dieses System hat kein systemd."
    tools
    mkdir -p "$STATE"
    case "$word" in
        menue) one_at_a_time; menu ;;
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
