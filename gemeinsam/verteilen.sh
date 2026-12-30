#!/bin/bash
# Kopiert die gemeinsamen Teile in die vier Projekte neben diesem Ordner. Danach dort bauen, testen und einchecken.
set -euo pipefail
cd "$(dirname "$0")"
to() { # Projekt, Namensraum, Kurzname, Name
    local target=../../$1
    [ -d "$target/web" ] || { echo "$1 liegt nicht daneben"; return; }
    sed "s/NAMESPACE/$2/; s/PROGRAM/$3/" Updates.cs > "$target/src/$2/Updates.cs"
    sed "s/NAMESPACE/$2/; s/PROGRAM/$3/" UpdateTests.cs > "$target/tests/$2.Tests/UpdateTests.cs"
    sed "s/PROGRAM/$3/; s/TITLE__/$4/" build.yml > "$target/.github/workflows/build.yml"
    cp UpdateCard.vue SiteFooter.vue "$target/web/src/components/"
    cp AboutPage.vue ChangelogPage.vue "$target/web/src/pages/"
    cp LIZENZEN.txt "$target/packaging/"
    # Alles bis auf die letzte Zeile, die sagt, welches Programm es ist
    { grep -v '^export const ich' programm.ts; grep '^export const ich' "$target/web/src/programm.ts"; } > "$target/web/src/programm.neu" && mv "$target/web/src/programm.neu" "$target/web/src/programm.ts"
    echo "$1"
}
to drohnen-flugzeit-kalkulation FlightTime.Server flugzeit "Drohnen Flugzeit Kalkulation"
to gewaesser-drift WaterDrift.Server drift "Gewässer-Drift"
to abgesucht-karte SeenMap.Server abgesucht "Abgesucht-Karte"
to land-suche LandSearch.Server landsuche "Land-Suche"
