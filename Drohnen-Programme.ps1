<#
Installiert und aktualisiert die Drohnen-Programme unter Windows 10 und 11.

  Drohnen-Programme.bat doppelklicken                              Menü
  Drohnen-Programme.ps1 installieren flugzeit,drift                ohne Menü
  Drohnen-Programme.ps1 aktualisieren [Programme] [trotzdem]       trotzdem: auch während einer Suche oder eines Fluges
  Drohnen-Programme.ps1 suchen | liste
  Drohnen-Programme.ps1 entfernen drift
  Drohnen-Programme.ps1 kanal beta | stabil
  Drohnen-Programme.ps1 schluessel                                 Zugang zu nicht öffentlichen Repositories
#>
param([Parameter(Position = 0)][string]$Action = 'menue', [Parameter(Position = 1, ValueFromRemainingArguments = $true)][string[]]$Names = @())

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue' # sonst dauert das Laden ein Vielfaches
Set-StrictMode -Version 2
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

$ScriptVersion = '0.1.0-beta.1'
$Owner = if ($env:DP_OWNER) { $env:DP_OWNER } else { 'denni95112' }
$Api = if ($env:DP_API) { $env:DP_API } else { 'https://api.github.com' }
# Auch aus einer 32-Bit-PowerShell der richtige Ordner. Unter "Programme" dürfen nur Administratoren schreiben: Das Skript läuft später
# mit allen Rechten. Allein in Daten\<Programm> schreibt der Dienst
$Root = Join-Path $(if ($env:ProgramW6432) { $env:ProgramW6432 } else { $env:ProgramFiles }) 'Drohnen-Programme'
$State = Join-Path $Root 'Verwaltung'
$Self = Join-Path $State 'Drohnen-Programme.ps1'
$PowerShell = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"

$Programs = [ordered]@{
    flugzeit  = @{ Name = 'Drohnen Flugzeit Kalkulation'; Repo = 'drohnen-flugzeit-kalkulation'; Port = 5080; Exe = 'Flugzeit'; Rule = 'Drohnen Flugzeit Kalkulation'; Text = 'Wann muss die Drohne umkehren?' }
    drift     = @{ Name = 'Gewässer-Drift'; Repo = 'gewaesser-drift'; Port = 5090; Exe = 'Drift'; Rule = 'Gewaesser-Drift'; Text = 'Wo treibt jemand im Wasser? (Ostfriesland)' }
    abgesucht = @{ Name = 'Abgesucht-Karte'; Repo = 'abgesucht-karte'; Port = 5100; Exe = 'Abgesucht'; Rule = 'Abgesucht-Karte'; Text = 'Was haben die Kameras schon gesehen?' }
    landsuche = @{ Name = 'Land-Suche'; Repo = 'land-suche'; Port = 5110; Exe = 'Landsuche'; Rule = 'Land-Suche'; Text = 'Wo wird an Land gesucht, welche Busse und Bahnen?' }
}

function Say([string]$text) { Write-Host $text }

# ---- Ordner ----
function Get-Folder([string]$id) { Join-Path $Root $Programs[$id].Exe }
function Get-Data([string]$id) { Join-Path (Join-Path $Root 'Daten') $Programs[$id].Exe }
function Get-ServicePath([string]$id) {
    $service = Get-CimInstance Win32_Service -Filter "Name='$($Programs[$id].Exe)'" -ErrorAction SilentlyContinue
    if ($service) { [string]$service.PathName } else { '' }
}
function Test-Installed([string]$id) {
    $exe = Join-Path (Get-Folder $id) "$($Programs[$id].Exe).exe"
    (Test-Path -LiteralPath $exe) -and (Get-ServicePath $id).StartsWith("`"$exe`"", [StringComparison]::OrdinalIgnoreCase)
}
# Früher von Hand eingerichtet, zum Beispiel in C:\Landsuche: der Ordner davon
function Get-HandFolder([string]$id) {
    $path = Get-ServicePath $id
    if (-not $path -or (Test-Installed $id) -or $path -notmatch '^"?(.+)\\[^\\"]+\.exe') { return '' }
    $folder = $Matches[1]
    if ($folder -eq (Get-Folder $id)) { return '' }
    return $folder
}

# rmdir löscht eine Verknüpfung auf einen anderen Ordner, ohne ihr zu folgen. Remove-Item der PowerShell 5.1 tut das nicht sicher
function Remove-Folder([string]$folder) {
    for ($i = 0; $i -lt 20 -and (Test-Path -LiteralPath $folder); $i++) {
        if ($i) { Start-Sleep -Milliseconds 500 }
        $null = & "$env:SystemRoot\System32\cmd.exe" /d /c "rmdir /s /q `"$folder`" 2>nul"
    }
    if (Test-Path -LiteralPath $folder) { throw "Der Ordner $folder lässt sich nicht löschen." }
}
# Ein Virenscanner hält neue Dateien manchmal kurz fest
function Move-Folder([string]$from, [string]$to) {
    for ($i = 0; ; $i++) {
        try { [IO.Directory]::Move($from, $to); return } catch { if ($i -ge 40) { throw "Der Ordner $from lässt sich nicht umbenennen. Ist dort noch eine Datei offen?" }; Start-Sleep -Milliseconds 500 }
    }
}
# Der Inhalt steht auf der Platte, bevor der alte verschwindet
function Write-Safe([string]$file, [string]$text) {
    $bytes = (New-Object Text.UTF8Encoding($false)).GetBytes($text)
    $stream = New-Object IO.FileStream("$file.neu", [IO.FileMode]::Create, [IO.FileAccess]::Write, [IO.FileShare]::None)
    try { $stream.Write($bytes, 0, $bytes.Length); $stream.Flush($true) } finally { $stream.Dispose() }
    if (Test-Path -LiteralPath $file) { [IO.File]::Replace("$file.neu", $file, [NullString]::Value) } else { [IO.File]::Move("$file.neu", $file) }
}
# Alles in diesem Ordner steht wirklich auf der Platte und nicht nur im Speicher von Windows
function Sync-Folder([string]$folder) {
    foreach ($file in Get-ChildItem -LiteralPath $folder -Recurse -Force -File) {
        $stream = [IO.File]::Open($file.FullName, 'Open', 'ReadWrite', 'ReadWrite'); try { $stream.Flush($true) } finally { $stream.Dispose() }
    }
}
function Set-Rights([string]$folder, [string[]]$rights) {
    $null = & icacls.exe $folder /inheritance:r /grant:r '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-544:(OI)(CI)F' @rights /Q
    if ($LASTEXITCODE -ne 0) { throw "Die Rechte von $folder ließen sich nicht setzen." }
}
# Darin liegen der Key von UAV-BOS und die Suchen. Der Dienst kommt erst hinein, wenn der Ordner fertig gefüllt ist (Register-Program)
function New-DataFolder([string]$folder) {
    $null = New-Item -ItemType Directory -Force $folder
    Set-Rights $folder @()
}
# Der Dienst darf in diesen Ordner schreiben und könnte aus ihm eine Verknüpfung machen. Dorthin geht das Skript nicht
function Assert-Plain([string]$folder) {
    if ((Test-Path -LiteralPath $folder) -and ((Get-Item -LiteralPath $folder -Force).Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw "$folder ist eine Verknüpfung auf einen anderen Ordner." }
}

function Get-Port([string]$folder, [int]$usual) {
    $file = Join-Path $folder 'appsettings.json'
    if ((Test-Path -LiteralPath $file) -and [IO.File]::ReadAllText($file) -match '"Urls"\s*:\s*"[^"]*:(\d+)') { return [int]$Matches[1] }
    return $usual
}
function Get-InstalledVersion([string]$id, [string]$folder = (Get-Folder $id)) {
    $file = Join-Path $folder 'VERSION'
    if (Test-Path -LiteralPath $file) { return [IO.File]::ReadAllText($file).Trim() }
    # Ältere Pakete haben keine Datei VERSION, dann sagt es das laufende Programm
    try { return [string](Invoke-RestMethod -UseBasicParsing -TimeoutSec 5 "http://localhost:$(Get-Port $folder $Programs[$id].Port)/api/session").version } catch { return '' }
}

# 0.3.0-beta.2 kommt nach 0.3.0-beta.1 und vor 0.3.0
function Test-Newer([string]$version, [string]$than) {
    if (-not $than) { return $true }
    $a = $version.Split([char[]]'-', 2); $b = $than.Split([char[]]'-', 2)
    $x = [version]$a[0]; $y = [version]$b[0]
    if ($x -ne $y) { return $x -gt $y }
    if ($a.Count -eq 1 -or $b.Count -eq 1) { return $a.Count -eq 1 -and $b.Count -gt 1 }
    $p = $a[1].Split('.'); $q = $b[1].Split('.')
    for ($i = 0; $i -lt [Math]::Min($p.Count, $q.Count); $i++) {
        if ($p[$i] -ceq $q[$i]) { continue }
        $isP = $p[$i] -match '^\d+$'; $isQ = $q[$i] -match '^\d+$'
        if ($isP -and $isQ) { return [int]$p[$i] -gt [int]$q[$i] }
        if ($isP -ne $isQ) { return $isQ }
        return [string]::CompareOrdinal($p[$i], $q[$i]) -gt 0
    }
    return $p.Count -gt $q.Count
}

# ---- GitHub ----
function Get-Channel { $file = Join-Path $State 'kanal'; if ((Test-Path $file) -and [IO.File]::ReadAllText($file).Trim() -eq 'stabil') { 'stabil' } else { 'beta' } }
function Get-Token {
    if ($env:DP_TOKEN) { return $env:DP_TOKEN }
    $file = Join-Path $State 'geheim\token'
    if (Test-Path $file) { return [IO.File]::ReadAllText($file).Trim() }
    return ''
}

# Woran es liegt: netz, zugang (oder das Repository gibt es nicht), grenze (zu viele Anfragen), keine (Version)
$script:Problem = ''
function Invoke-GitHub([string]$url, [string]$accept, [string]$file) {
    $token = Get-Token
    # Ein abgelaufener Schlüssel darf den Weg zu öffentlichen Repositories nicht versperren
    foreach ($key in @(@($token, '') | Select-Object -Unique)) {
        $headers = @{ Accept = $accept; 'X-GitHub-Api-Version' = '2022-11-28'; 'User-Agent' = 'drohnen-programme' }
        if ($key) { $headers.Authorization = "Bearer $key" }
        for ($try = 1; $try -le 3; $try++) {
            $script:Problem = 'netz'
            try {
                if ($file) { Invoke-WebRequest -UseBasicParsing -TimeoutSec 1800 -Headers $headers -OutFile $file $url; $script:Problem = ''; return }
                $answer = Invoke-RestMethod -UseBasicParsing -TimeoutSec 60 -Headers $headers $url
                $script:Problem = ''
                return $answer
            } catch {
                $response = if ($_.Exception.PSObject.Properties['Response']) { $_.Exception.Response } else { $null }
                $code = if ($response) { [int]$response.StatusCode } else { 0 }
                if ($code -in 401, 404) { $script:Problem = 'zugang'; break }
                if ($code -in 403, 429) { $script:Problem = 'grenze'; break }
                if ($try -lt 3) { Start-Sleep 2 }
            }
        }
        if ($script:Problem -ne 'zugang') { break }
    }
    throw (Get-Why)
}
function Get-Why {
    switch ($script:Problem) {
        'keine' { "Es gibt noch keine Version$(if ((Get-Channel) -eq 'stabil') { ' ohne Beta' })." }
        'zugang' { if (Get-Token) { 'GitHub lässt den Zugang nicht zu. Ist der Schlüssel abgelaufen?' } else { 'GitHub lässt den Zugang nicht zu. Solange die Programme nicht öffentlich sind, fehlt der Zugangsschlüssel.' } }
        'grenze' { 'GitHub nimmt gerade keine weiteren Anfragen an. Versuche es in einer Stunde noch einmal.' }
        default { 'GitHub ist nicht erreichbar.' }
    }
}

# Neueste Version dieses Kanals. Entwürfe zählen nie, Betas nur im Kanal beta
function Get-Newest([string]$repo) {
    $all = Invoke-GitHub "$Api/repos/$Owner/$repo/releases?per_page=50" 'application/vnd.github+json' ''
    $best = $null
    foreach ($release in @($all)) {
        if (-not $release -or $release.draft -or ($release.prerelease -and (Get-Channel) -eq 'stabil')) { continue }
        if ($release.tag_name -notmatch '^\d+\.\d+\.\d+(-[0-9A-Za-z.]+)?$') { continue }
        if (-not $best -or (Test-Newer $release.tag_name $best.tag_name)) { $best = $release }
    }
    if (-not $best) { $script:Problem = 'keine'; throw (Get-Why) }
    return $best
}

function Save-Asset($release, [string]$name, [string]$target) {
    $asset = @($release.assets | Where-Object { $_.name -eq $name })
    if ($asset.Count -ne 1) { throw "Das Paket $name fehlt im Release." }
    $null = Invoke-GitHub $asset[0].url 'application/octet-stream' $target
}

# Nur ein vollständiges und unverändertes Paket wird benutzt
function Get-Checked($release, [string]$name, [string]$folder) {
    $file = Join-Path $folder $name; $sums = Join-Path $folder 'SHA256SUMS.txt'
    try { Save-Asset $release $name $file; Save-Asset $release 'SHA256SUMS.txt' $sums } catch { throw "Das Paket $name ließ sich nicht laden. Es ist nichts geändert." }
    $line = @([IO.File]::ReadAllLines($sums) | Where-Object { $_ -match "^([0-9a-f]{64}) [ *]$([regex]::Escape($name))$" })
    if ($line.Count -ne 1 -or (Get-FileHash -Algorithm SHA256 -LiteralPath $file).Hash -ne $line[0].Substring(0, 64)) { throw 'Das geladene Paket ist beschädigt. Es ist nichts geändert.' }
    return $file
}

# ---- Stand für die Seite des Programms ----
function Set-Status([string]$id, [string]$what, [string]$message, $release = $null) {
    $file = Join-Path $State "status\$id.json"
    $old = $null
    if (Test-Path $file) { try { $old = [IO.File]::ReadAllText($file) | ConvertFrom-Json } catch { $old = $null } }
    $status = [ordered]@{ installed = (Get-InstalledVersion $id); state = $what; message = $message; channel = (Get-Channel); changedAt = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds(); available = $null; notes = ''; url = $null }
    if ($release) {
        $notes = [string]$release.body
        $status.available = $release.tag_name; $status.url = $release.html_url; $status.notes = $notes.Substring(0, [Math]::Min(3000, $notes.Length))
    } elseif ($old) { $status.available = $old.available; $status.url = $old.url; $status.notes = $old.notes }
    try { Write-Safe $file ($status | ConvertTo-Json) } catch { Write-Warning 'Der Stand für die Seite ließ sich nicht speichern.' } # Platte voll: lieber der alte Stand als keiner
}

function Find-Update([string]$id) {
    try { Set-Status $id 'ready' '' (Get-Newest $Programs[$id].Repo); return $true } catch { Set-Status $id 'ready' $_.Exception.Message; return $false }
}

# ---- Merkzettel ----
# Im Fahrzeug geht der Strom aus, wann er will. Darum liegt immer eine vollständige Version auf der Platte: Die neue wird daneben fertig
# ausgepackt und erst dann durch Umbenennen getauscht. Ein Merkzettel sagt, dass etwas angefangen ist. Liegt er nach dem Start noch da,
# bringt Repair-All die vorige Version mit ihren Daten zurück.
function Get-Notes([string]$id) {
    $notes = @{}
    $file = Join-Path $State "laufend\$id"
    if (Test-Path -LiteralPath $file) { foreach ($line in [IO.File]::ReadAllLines($file)) { $pair = $line.Split([char[]]'=', 2); if ($pair.Count -eq 2) { $notes[$pair[0]] = $pair[1] } } }
    return $notes
}
function Add-Note([string]$id, [string]$name, [string]$value) {
    $notes = Get-Notes $id; $notes[$name] = $value
    Write-Safe (Join-Path $State "laufend\$id") ((@($notes.Keys | ForEach-Object { "$_=$($notes[$_])" }) -join "`n") + "`n")
}
function Clear-Notes([string]$id) { $file = Join-Path $State "laufend\$id"; if (Test-Path -LiteralPath $file) { [IO.File]::Delete($file) } }

# Bricht das Skript an dieser Stelle ab, wie bei einem Stromausfall. Nur für die Prüfung
function Step([string]$name) { if ($env:DP_STECKER -eq $name) { [Diagnostics.Process]::GetCurrentProcess().Kill(); Start-Sleep 60 } }

# ---- Dienst ----
function Test-Running([int]$port) {
    for ($i = 0; $i -lt 60; $i++) {
        try { $null = Invoke-RestMethod -UseBasicParsing -TimeoutSec 3 "http://localhost:$port/api/session"; return $true } catch { Start-Sleep 1 }
    }
    return $false
}
# Läuft gerade ein Flug oder eine Suche? Das Programm selbst weiß es. Ältere kennen die Frage nicht
function Get-Busy([int]$port) {
    try { $answer = Invoke-RestMethod -UseBasicParsing -TimeoutSec 5 "http://localhost:$port/api/beschaeftigt"; if ($answer.busy) { return [string]$answer.busy } } catch { $null = $_ }
    return ''
}

function Stop-Program([string]$id) {
    $service = Get-Service $Programs[$id].Exe -ErrorAction SilentlyContinue
    if (-not $service) { return }
    if ($service.Status -ne 'Stopped') { Stop-Service $service.Name -Force -ErrorAction SilentlyContinue -WarningAction SilentlyContinue }
    try { $service.WaitForStatus('Stopped', [TimeSpan]::FromSeconds(40)) } catch { throw 'Der Dienst lässt sich nicht beenden.' }
    Start-Sleep 1 # Windows gibt die Dateien erst danach frei
}
function Start-Program([string]$id) { try { Start-Service $Programs[$id].Exe -WarningAction SilentlyContinue; return $true } catch { return $false } }

function Set-ServicePath([string]$id, [string]$path) {
    $result = Get-CimInstance Win32_Service -Filter "Name='$($Programs[$id].Exe)'" | Invoke-CimMethod -MethodName Change -Arguments @{ PathName = $path }
    if ($result.ReturnValue -ne 0) { throw "Der Dienst ließ sich nicht ändern ($($result.ReturnValue))." }
}

function Set-Firewall([string]$id, [string]$exe) {
    $rule = $Programs[$id].Rule
    $null = & netsh.exe advfirewall firewall delete rule name="$rule"
    # Andere Rechner im selben Netz dürfen die Seite öffnen
    if ($exe) { $null = & netsh.exe advfirewall firewall add rule name="$rule" dir=in action=allow protocol=TCP program="$exe" remoteip=localsubnet profile=any }
}

function Register-Program([string]$id) {
    $p = $Programs[$id]; $exe = Join-Path (Get-Folder $id) "$($p.Exe).exe"
    $path = "`"$exe`" --data=`"$(Get-Data $id)`""
    # Erst startet er nicht von selbst: Bis zur nächsten Zeile hätte ein neuer Dienst alle Rechte
    if (-not (Get-Service $p.Exe -ErrorAction SilentlyContinue)) { $null = New-Service -Name $p.Exe -BinaryPathName $path -DisplayName $p.Rule -StartupType Manual }
    $null = & sc.exe config $p.Exe obj= 'NT AUTHORITY\LocalService'
    if ($LASTEXITCODE -ne 0) { throw 'Der Dienst ließ sich nicht einrichten.' }
    Set-ServicePath $id $path
    $null = & sc.exe config $p.Exe start= delayed-auto
    if ($LASTEXITCODE -ne 0) { throw 'Der Dienst ließ sich nicht einrichten.' }
    $null = & sc.exe failure $p.Exe reset= 86400 actions= restart/5000/restart/15000/restart/60000
    # Nur dieser eine Dienst: Alle vier laufen unter demselben Konto und sollen nicht an die Daten der anderen kommen
    $null = & sc.exe sidtype $p.Exe unrestricted
    Assert-Plain (Get-Data $id)
    Set-Rights (Get-Data $id) "NT SERVICE\$($p.Exe):(OI)(CI)M"
    Set-Firewall $id $exe
}

# ---- Sicherung ----
# Kopiert Daten, ohne Verknüpfungen zu folgen: In diesen Ordner schreibt der Dienst
function Copy-Data([string]$from, [string]$to, [string[]]$without) {
    $null = & robocopy.exe $from $to /E /XJ /COPY:DAT /DCOPY:DAT /R:3 /W:1 /NFL /NDL /NJH /NJS /NP /XF 'update-wunsch*' @without
    if ($LASTEXITCODE -ge 8) { throw 'Die Daten ließen sich nicht kopieren. Ist der Speicher voll?' }
}

function Save-Backup([string]$id, [string]$version) {
    $target = Join-Path $State 'sicherung'; $work = Join-Path $State "laden\sicherung-$id"
    $file = Join-Path $target "$id-$(if ($version) { $version } else { 'unbekannt' })-$(Get-Date -Format yyyyMMdd-HHmmss).zip"
    Assert-Plain (Get-Data $id)
    Remove-Folder $work
    $null = New-Item -ItemType Directory -Force $work
    try {
        # Ohne Fahrplan: Der lässt sich wieder laden und ist groß
        Copy-Data (Get-Data $id) $work 'fahrplan*'
        [IO.Compression.ZipFile]::CreateFromDirectory($work, "$file.neu")
        $zip = [IO.Compression.ZipFile]::OpenRead("$file.neu")
        try { $entries = @($zip.Entries | Where-Object { $_.Name }).Count } finally { $zip.Dispose() }
        if ($entries -ne @(Get-ChildItem -LiteralPath $work -Recurse -Force -File).Count) { throw 'Die Sicherung ist unvollständig.' }
        $stream = [IO.File]::Open("$file.neu", 'Open', 'ReadWrite'); try { $stream.Flush($true) } finally { $stream.Dispose() }
        [IO.File]::Move("$file.neu", $file)
    } finally { Remove-Folder $work }
    # Diese und die zwei neuesten anderen bleiben, auch wenn die Uhr einmal falsch ging
    Get-ChildItem $target -Filter "$id-*.zip" | Where-Object { $_.FullName -ne $file } | Sort-Object LastWriteTimeUtc -Descending | Select-Object -Skip 2 | Remove-Item -Force -ErrorAction SilentlyContinue
    return $file
}

# Stellt die Daten aus der Sicherung wieder her, auch wenn mittendrin der Strom ausfällt
# Erster Teil, während das Programm noch läuft: auspacken. Ist die Platte voll, ist damit noch nichts gestört
function Expand-Backup([string]$id, [string]$backup) {
    $data = Get-Data $id
    if ((Get-Notes $id)['daten'] -eq 'bereit') { return }
    Remove-Folder "$data.wieder"
    New-DataFolder "$data.wieder"
    [IO.Compression.ZipFile]::ExtractToDirectory($backup, "$data.wieder")
    Sync-Folder "$data.wieder"
    Add-Note $id 'daten' 'bereit'
}
function Restore-Data([string]$id) {
    $data = Get-Data $id
    Assert-Plain $data
    if (Test-Path -LiteralPath "$data.wieder") {
        if ((Test-Path -LiteralPath $data) -and -not (Test-Path -LiteralPath "$data.kaputt")) { Move-Folder $data "$data.kaputt" }
        Step 'daten'
        Move-Folder "$data.wieder" $data
    }
    if (Test-Path -LiteralPath "$data.kaputt") {
        # Lief das Programm nach einem ersten Versuch weiter, steht darin vielleicht etwas Neues: Dann bleibt der Ordner liegen
        if ((Get-Notes $id)['versuch']) { Move-Folder "$data.kaputt" "$data.vor-$(Get-Date -Format yyyyMMdd-HHmmss)"; return }
        Get-ChildItem -LiteralPath "$data.kaputt" -Filter 'fahrplan-*.bin' -File -Force | Where-Object { -not ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) } | ForEach-Object { try { [IO.File]::Move($_.FullName, (Join-Path $data $_.Name)) } catch { $null = $_ } }
        Remove-Folder "$data.kaputt"
    }
}

# Zurück zu dem, was vorher war. Jeder Schritt darf auch ein zweites Mal kommen
function Undo([string]$id) {
    $folder = Get-Folder $id; $data = Get-Data $id; $notes = Get-Notes $id; $exe = $Programs[$id].Exe
    # Hat die neue Version nie laufen können, sind die Daten ohnehin die alten
    $isBack = $notes['zurueck'] -or ($notes['sicherung'] -and $notes['gestartet'] -and (Test-Path -LiteralPath "$folder.alt"))
    if ($isBack) { Expand-Backup $id $notes['sicherung'] }
    Stop-Program $id
    if ($notes['vonhand']) {
        # Der alte Ordner ist unberührt, es fehlt nur der Weg dorthin
        Set-ServicePath $id $notes['vonhand']
        Set-Firewall $id ([regex]::Match($notes['vonhand'], '^"?(.+?\.exe)').Groups[1].Value)
        Remove-Folder $folder
        if ($notes['kopie']) { Remove-Folder $data }
        if ($notes['weggelegt'] -and (Test-Path -LiteralPath $notes['weggelegt'])) { Move-Folder $notes['weggelegt'] $data }
    } elseif ($notes['art'] -eq 'hand') {
        $null = $id # noch vor dem ersten Schritt
    } elseif ($notes['art'] -eq 'neu') {
        if (Get-Service $exe -ErrorAction SilentlyContinue) { $null = & sc.exe delete $exe }
        Set-Firewall $id ''
        Remove-Folder $folder
    } else {
        if (Test-Path -LiteralPath "$folder.alt") {
            if ($isBack) { Add-Note $id 'zurueck' 'ja' } # zuerst merken, dann tauschen
            Remove-Folder $folder
            Move-Folder "$folder.alt" $folder
        }
        Step 'zurueck'
        if ($isBack) { Restore-Data $id }
        Register-Program $id
    }
    Remove-Folder "$folder.neu"
    Clear-Notes $id
}

# Was übrig ist, stört niemanden. Hält jemand noch eine Datei fest, klappt es beim nächsten Mal
function Clear-Rest([string]$folder) { try { Remove-Folder $folder } catch { Write-Warning $_.Exception.Message } }

# Nach einem Stromausfall: Was angefangen war, wird zurückgenommen. Danach ist nichts Halbes mehr da
function Repair-All {
    foreach ($id in $Programs.Keys) {
        $isOpen = Test-Path -LiteralPath (Join-Path $State "laufend\$id")
        # Ging es schon einmal nicht, stört es nicht alle zwei Minuten den Betrieb, sondern erst wieder beim Start oder von Hand
        if ($isOpen -and $Action -eq 'wunsch' -and (Get-Notes $id)['versuch']) { continue }
        if ($isOpen) {
            $isNew = (Get-Notes $id)['art'] -eq 'neu'
            try {
                Undo $id
                Say "$($Programs[$id].Name): Eine unterbrochene Installation ist zurückgenommen."
                if (Test-Installed $id) { Set-Status $id 'failed' 'Das letzte Update wurde unterbrochen. Die vorige Version läuft weiter, die Daten sind unverändert.' }
            } catch {
                Write-Warning "$($Programs[$id].Name): $($_.Exception.Message) Sicherung: $((Get-Notes $id)['sicherung'])"
                try { Add-Note $id 'versuch' 'ja' } catch { $null = $_ }
            }
            if (-not $isNew) { $null = Start-Program $id }
        }
        if (-not (Test-Path -LiteralPath (Join-Path $State "laufend\$id"))) {
            foreach ($end in 'neu', 'alt', 'auspacken') { Clear-Rest "$(Get-Folder $id).$end" }
            # Die Sperre haben wir: Wer jetzt noch "läuft", wurde beim Laden unterbrochen
            $file = Join-Path $State "status\$id.json"
            if ((Test-Path -LiteralPath $file) -and [IO.File]::ReadAllText($file) -match '"state":\s*"running"') { Set-Status $id 'ready' 'Das Laden wurde unterbrochen.' }
        }
    }
    Get-ChildItem -LiteralPath (Join-Path $State 'laden') -Directory | ForEach-Object { Clear-Rest $_.FullName }
    Get-ChildItem -LiteralPath (Join-Path $State 'sicherung') -Filter '*.neu' | Remove-Item -Force -ErrorAction SilentlyContinue
}

# ---- Installieren und aktualisieren ----
function Install-Program([string]$id) {
    $p = $Programs[$id]; $folder = Get-Folder $id; $data = Get-Data $id
    $isUpdate = Test-Installed $id
    $hand = Get-HandFolder $id
    $work = Join-Path $State "laden\$id"; $isBegun = $false; $version = ''
    try {
        $current = if ($hand) { $hand } else { $folder }
        $old = if ($isUpdate -or $hand) { Get-InstalledVersion $id $current } else { '' }
        $release = Get-Newest $p.Repo
        $version = $release.tag_name
        if ($isUpdate -and -not (Test-Newer $version $old)) { Say "$($p.Name) ist aktuell ($old)."; Set-Status $id 'ready' '' $release; return $true }
        if ($hand -and $old -and (Test-Newer $old $version)) { throw "In $hand läuft schon die neuere Version $old. Es ist nichts geändert." }
        Say "$($p.Name) $version wird geladen..."
        if ($isUpdate) { Set-Status $id 'running' "Version $version wird geladen." $release }
        Remove-Folder $work
        $null = New-Item -ItemType Directory -Force $work
        $zip = Get-Checked $release "$id-$version-win-x64.zip" $work
        $port = Get-Port $current $p.Port
        try {
            # Gleich am Ziel auspacken: Beim Verschieben nähme es sonst die engeren Rechte von "laden" mit
            Remove-Folder "$folder.auspacken"; Remove-Folder "$folder.neu"
            [IO.Compression.ZipFile]::ExtractToDirectory($zip, "$folder.auspacken")
            $new = "$folder.auspacken\$id-$version-win-x64"
            if (-not (Test-Path -LiteralPath (Join-Path $new "$($p.Exe).exe"))) { throw 'unvollständig' }
            # Die sind für die Einrichtung von Hand und gingen hier an den falschen Ordner
            Get-ChildItem -LiteralPath $new -File | Where-Object { $_.Extension -eq '.bat' -or $_.Name -eq 'LIESMICH.txt' } | Remove-Item -Force
            # Ein eigener Port bleibt
            $settings = Join-Path $new 'appsettings.json'
            [IO.File]::WriteAllText($settings, ([IO.File]::ReadAllText($settings) -replace '("Urls"\s*:\s*"[^"]*:)\d+', "`${1}$port"), (New-Object Text.UTF8Encoding($false)))
            Sync-Folder $new
            Move-Folder $new "$folder.neu"
            Remove-Folder "$folder.auspacken"
        } catch { throw 'Das Paket ließ sich nicht auspacken. Ist der Speicher voll? Es ist nichts geändert.' }

        # Das Laden kann dauern: Erst jetzt zählt, ob gerade jemand das Programm braucht
        if (($isUpdate -or $hand) -and -not $env:DP_TROTZDEM) {
            $busy = Get-Busy $port
            if ($busy) { Say "Trotzdem: Drohnen-Programme.bat aktualisieren $id trotzdem"; throw $busy }
        }

        # Ab hier wird zu Ende gebracht oder zurückgenommen
        if ($isUpdate) { Set-Status $id 'running' "Version $version wird installiert." $release }
        Add-Note $id 'art' $(if ($isUpdate) { 'update' } elseif ($hand) { 'hand' } else { 'neu' })
        $isBegun = $true
        Step 'gemerkt'
        if ($isUpdate) {
            Assert-Plain $data
            Remove-Folder "$folder.alt"
            Stop-Program $id
            try { $backup = Save-Backup $id $old } catch { throw 'Die Sicherung ließ sich nicht anlegen. Ist der Speicher voll?' }
            Add-Note $id 'sicherung' $backup
            Step 'gesichert'
            Move-Folder $folder "$folder.alt"
            Step 'weg'
        } else {
            if ($hand) {
                Add-Note $id 'vonhand' (Get-ServicePath $id)
                Stop-Program $id
                $source = Join-Path $hand 'daten'
                if (Test-Path -LiteralPath $source) {
                    # Es zählt, womit bisher gearbeitet wurde. Daten einer früheren Installation bleiben daneben liegen
                    if (Test-Path -LiteralPath $data) {
                        $aside = "$data.vor-$(Get-Date -Format yyyyMMdd-HHmmss)"
                        Add-Note $id 'weggelegt' $aside
                        Move-Folder $data $aside
                        Say "Daten einer früheren Installation liegen jetzt in $aside."
                    }
                    Add-Note $id 'kopie' 'ja'
                    New-DataFolder $data
                    Copy-Data $source $data
                    Sync-Folder $data
                }
                Step 'kopiert'
            }
            Remove-Folder $folder # von einem früheren Versuch
        }
        Move-Folder "$folder.neu" $folder
        if (-not (Test-Path -LiteralPath $data)) { New-DataFolder $data }
        Step 'getauscht'
        Register-Program $id
        Add-Note $id 'gestartet' 'ja'
        if (-not (Start-Program $id) -or -not (Test-Running $port)) { throw 'startet nicht' }
        Step 'laeuft'
        Clear-Notes $id
        $isBegun = $false
        Set-Status $id 'done' "Version $version ist installiert." $release
        Clear-Rest "$folder.alt"
        Say "$($p.Name) $version läuft: http://localhost:$port, im Netzwerk http://$($env:COMPUTERNAME):$port"
        if ($hand) { Say "Der alte Ordner $hand wird nicht mehr gebraucht. Er liegt noch da, mit den Daten bis jetzt." }
        return $true
    } catch {
        $text = $_.Exception.Message
        if ($isBegun) {
            $hadStarted = (Get-Notes $id)['gestartet']; $saved = (Get-Notes $id)['sicherung']
            try {
                Undo $id
                if ($isUpdate -or $hand) {
                    if ((Start-Program $id) -and (Test-Running $port)) {
                        $text = if ($hadStarted) { "Version $version startet nicht. Die vorige Version läuft wieder, die Daten sind unverändert." } else { "$text Es ist nichts geändert." }
                    } else { $text = "Weder die neue noch die vorige Version startet. Einzelheiten stehen in der Ereignisanzeige. Sicherung: $saved" }
                } elseif ($hadStarted) { $text = 'Das Programm startet nicht. Einzelheiten stehen in der Ereignisanzeige unter Anwendung, Quelle .NET Runtime.' }
            } catch { $text += " Zurücknehmen ging nicht: $($_.Exception.Message) Sicherung: $saved" }
        } else { try { Remove-Folder "$folder.neu"; Remove-Folder "$folder.auspacken" } catch { $null = $_ } }
        Write-Warning "$($p.Name): $text"
        if (Test-Installed $id) { Set-Status $id 'failed' $text }
        return $false
    } finally { try { Remove-Folder $work } catch { $null = $_ } }
}

function Remove-Program([string]$id) {
    $p = $Programs[$id]
    if (Get-HandFolder $id) { Say "$($p.Name) ist von Hand eingerichtet, in $(Get-HandFolder $id). Entferne es dort mit `"Dienst entfernen.bat`"."; return }
    if (-not (Test-Installed $id)) { Say "$($p.Name) ist nicht installiert."; return }
    Stop-Program $id
    $null = & sc.exe delete $p.Exe
    Set-Firewall $id ''
    Remove-Folder (Get-Folder $id)
    Remove-Item (Join-Path $State "status\$id.json") -ErrorAction SilentlyContinue
    Say "$($p.Name) ist entfernt. Einstellungen und Daten liegen noch in $(Get-Data $id), Sicherungen in $State\sicherung."
}

# ---- Einrichtung, tägliche Suche und der Knopf auf der Seite ----
function Initialize-State {
    $null = New-Item -ItemType Directory -Force $Root
    # Der Dienst liest seine Programmdateien und den Stand der Updates
    $null = & icacls.exe $Root /grant '*S-1-5-19:(OI)(CI)RX' /Q
    if ($LASTEXITCODE -ne 0) { throw 'Die Rechte ließen sich nicht setzen.' }
    foreach ($name in '', 'status', 'sicherung', 'laden', 'geheim', 'laufend') { $null = New-Item -ItemType Directory -Force (Join-Path $State $name) }
    $null = New-Item -ItemType Directory -Force (Join-Path $Root 'Daten')
    foreach ($name in 'sicherung', 'laden', 'geheim', 'laufend') { Set-Rights (Join-Path $State $name) @() }
}

function Register-Tasks {
    # Eine alte Datei aus dem Download-Ordner darf eine neuere nicht ersetzen
    if ($PSCommandPath -and $PSCommandPath -ne $Self) {
        $there = if (Test-Path -LiteralPath $Self) { [regex]::Match([IO.File]::ReadAllText($Self), "(?m)^\`$ScriptVersion = '([^']+)'").Groups[1].Value } else { '' }
        if (-not $there -or -not (Test-Newer $there $ScriptVersion)) { Copy-Script $PSCommandPath }
    }
    $user = New-ScheduledTaskPrincipal -UserId 'S-1-5-18' -LogonType ServiceAccount -RunLevel Highest
    $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable -MultipleInstances IgnoreNew -ExecutionTimeLimit (New-TimeSpan -Hours 2)
    $run = { param($word) New-ScheduledTaskAction -Execute $PowerShell -Argument "-NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$Self`" $word" }
    $null = Register-ScheduledTask -Force -TaskName 'Drohnen-Programme reparieren' -Principal $user -Settings $settings -Action (& $run 'reparieren') -Trigger (New-ScheduledTaskTrigger -AtStartup)
    $start = New-ScheduledTaskTrigger -AtStartup; $start.Delay = 'PT5M'
    $null = Register-ScheduledTask -Force -TaskName 'Drohnen-Programme suchen' -Principal $user -Settings $settings -Action (& $run 'suchen') -Trigger $start, (New-ScheduledTaskTrigger -Daily -At '04:10')
    $often = New-ScheduledTaskTrigger -Once -At (Get-Date).AddMinutes(1) -RepetitionInterval (New-TimeSpan -Minutes 2)
    $null = Register-ScheduledTask -Force -TaskName 'Drohnen-Programme Wunsch' -Principal $user -Settings $settings -Action (& $run 'wunsch') -Trigger $often
}
function Copy-Script([string]$from) {
    # Windows PowerShell liest Umlaute nur mit dieser Kennung am Anfang richtig, darum wird die Datei Byte für Byte kopiert
    Copy-Item -Force -LiteralPath $from "$Self.neu"
    $stream = [IO.File]::Open("$Self.neu", 'Open', 'ReadWrite'); try { $stream.Flush($true) } finally { $stream.Dispose() }
    if (Test-Path -LiteralPath $Self) { [IO.File]::Replace("$Self.neu", $Self, [NullString]::Value) } else { [IO.File]::Move("$Self.neu", $Self) }
}

# Den Ordner darf das Programm beschreiben, darum zählt nur ein bekanntes Wort in einer einfachen Datei
function Get-Wish([string]$id) {
    $file = Join-Path (Get-Data $id) 'update-wunsch'
    $item = Get-Item -LiteralPath $file -Force -ErrorAction SilentlyContinue
    if (-not $item) { return '' }
    if ($item.PSIsContainer) { Remove-Folder $file; return '' }
    $word = ''
    # Einer von gestern gilt nicht mehr: Der Rechner war aus, und jetzt läuft vielleicht ein Einsatz
    $isFresh = [Math]::Abs(([DateTime]::UtcNow - $item.LastWriteTimeUtc).TotalMinutes) -le 10
    if ($isFresh -and -not ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -and $item.Length -lt 20) { $word = [IO.File]::ReadAllText($file).Trim() }
    [IO.File]::Delete($file)
    return $word
}

function Update-Self {
    try {
        $release = Get-Newest 'drohnen-programme'
        if (-not (Test-Newer $release.tag_name $ScriptVersion)) { return $false }
        $work = Join-Path $State 'laden\selbst'
        $null = New-Item -ItemType Directory -Force $work
        $file = Get-Checked $release 'Drohnen-Programme.ps1' $work
        $errors = $null
        $null = [Management.Automation.Language.Parser]::ParseFile($file, [ref]$null, [ref]$errors)
        if ($errors.Count) { return $false }
        Copy-Script $file
        Say "Das Installationsprogramm ist jetzt Version $($release.tag_name)."
        return $true
    } catch { return $false }
}

function Save-Token([string]$token) {
    $file = Join-Path $State 'geheim\token'
    if (-not $token) { Remove-Item $file -ErrorAction SilentlyContinue; Say 'Es ist kein Schlüssel mehr gespeichert.'; return }
    [IO.File]::WriteAllText($file, $token.Trim())
    Say 'Schlüssel gespeichert, nur Administratoren können ihn lesen.'
}
function Read-Token {
    Say 'Solange die Programme noch nicht öffentlich sind, braucht es einen Zugangsschlüssel von GitHub'
    Say '(github.com, Settings, Developer settings, Fine-grained tokens, nur Leserecht "Contents").'
    $secret = Read-Host -AsSecureString 'Schlüssel eingeben (leer: keinen)'
    Save-Token ([Runtime.InteropServices.Marshal]::PtrToStringBSTR([Runtime.InteropServices.Marshal]::SecureStringToBSTR($secret)))
}

function Install-All([string[]]$ids) {
    $isGood = $true
    # Zuerst die Aufgaben: Geht beim ersten Mal der Strom aus, räumt danach schon jemand auf
    Register-Tasks
    # Ein Fehler bei einem Programm hält die anderen nicht auf
    foreach ($id in $ids) { if (-not (Install-Program $id)) { $isGood = $false } }
    if ($isGood) { Say 'Fertig. Im Browser öffnen, ein Passwort festlegen und unter "Einstellungen" UAV-BOS eintragen.' } else { Say 'Nicht alles hat geklappt, siehe oben.' }
    return $isGood
}

function Show-List {
    Say "Installationsprogramm $ScriptVersion, Kanal: $(Get-Channel)"
    foreach ($id in $Programs.Keys) {
        $p = $Programs[$id]; $hand = Get-HandFolder $id
        if (Test-Installed $id) { Say ('  {0,-10} {1,-30} {2,-14} http://localhost:{3} ({4})' -f $id, $p.Name, (Get-InstalledVersion $id), (Get-Port (Get-Folder $id) $p.Port), (Get-Service $p.Exe).Status) }
        elseif ($hand) { Say ('  {0,-10} {1,-30} von Hand eingerichtet in {2}' -f $id, $p.Name, $hand) }
        else { Say ('  {0,-10} {1,-30} nicht installiert' -f $id, $p.Name) }
    }
}

function Show-Menu {
    try { $null = Get-Newest $Programs.flugzeit.Repo } catch {
        # Nur wenn wirklich der Zugang fehlt: Ohne Netz bleibt der gespeicherte Schlüssel, wie er ist
        if ($script:Problem -eq 'zugang') { Read-Token; $null = Get-Newest $Programs.flugzeit.Repo } elseif ($script:Problem -ne 'keine') { throw }
    }
    $ids = @($Programs.Keys); $chosen = @{}
    foreach ($id in $ids) { $chosen[$id] = (Test-Installed $id) -or [bool](Get-HandFolder $id) }
    while ($true) {
        Say ''
        Say 'Welche Programme sollen auf diesem Rechner laufen? Abgewählte bleiben, wie sie sind.'
        for ($i = 0; $i -lt $ids.Count; $i++) {
            $id = $ids[$i]; $has = if (Test-Installed $id) { " [$(Get-InstalledVersion $id)]" } elseif (Get-HandFolder $id) { ' [von Hand eingerichtet, wird übernommen]' } else { '' }
            Say ('  {0} [{1}] {2}: {3}{4}' -f ($i + 1), $(if ($chosen[$id]) { 'x' } else { ' ' }), $Programs[$id].Name, $Programs[$id].Text, $has)
        }
        $answer = ([string](Read-Host 'Nummer wählt an oder ab, Eingabe installiert, q bricht ab')).Trim()
        if ($answer -eq 'q') { Say 'Abgebrochen, es ist nichts geändert.'; return $true }
        if ($answer -eq '') { break }
        foreach ($number in ($answer -split '[ ,]+')) { if ($number -match '^[1-4]$') { $id = $ids[[int]$number - 1]; $chosen[$id] = -not $chosen[$id] } }
    }
    $wanted = @($ids | Where-Object { $chosen[$_] })
    if ($wanted.Count -eq 0) { Say 'Nichts gewählt, es ist nichts geändert.'; return $true }
    return Install-All $wanted
}

# Zum Prüfen der einzelnen Teile
if ($Action -eq 'nur-laden') { return }

Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
$names_ = @($Names | ForEach-Object { $_ -split '[,\s]+' } | Where-Object { $_ })
if (@($names_ | Where-Object { $_ -in 'trotzdem', '--trotzdem' }).Count) { $env:DP_TROTZDEM = '1'; $names_ = @($names_ | Where-Object { $_ -notin 'trotzdem', '--trotzdem' }) }
if ($Action -eq 'liste') { Show-List; exit 0 }
if (-not [Environment]::Is64BitOperatingSystem) { Write-Warning 'Die Programme brauchen ein 64-Bit-Windows.'; exit 1 }
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) { Write-Warning 'Dafür braucht es Administratorrechte. Starte Drohnen-Programme.bat, Windows fragt dann danach.'; exit 1 }

$null = New-Item -ItemType Directory -Force $State
$lock = $null
# Der Wunsch kommt alle zwei Minuten wieder, die anderen warten. Endet das Skript, egal wie, gibt Windows die Datei frei
for ($i = 0; -not $lock; $i++) {
    try { $lock = [IO.File]::Open((Join-Path $State 'sperre'), 'OpenOrCreate', 'ReadWrite', 'None') } catch {
        if ($Action -eq 'wunsch') { exit 0 }
        if ($i -eq 0) { Say 'Es läuft schon eine Installation, bitte warten...' }
        if ($i -ge 600) { Write-Warning 'Es läuft schon eine Installation.'; exit 1 }
        Start-Sleep 1
    }
}
$isGood = $true
try {
    Initialize-State
    Repair-All
    if ($Action -in 'installieren', 'entfernen' -and $names_.Count -eq 0) { throw "Welche Programme? $($Programs.Keys -join ', ')" }
    if ($Action -in 'installieren', 'aktualisieren', 'entfernen') { foreach ($id in $names_) { if (-not $Programs.Contains($id)) { throw "'$id' gibt es nicht. Bekannt sind: $($Programs.Keys -join ', ')" } } }
    if ($Action -in 'menue', 'aktualisieren' -and -not $env:DP_FRESH -and (Update-Self)) {
        $env:DP_FRESH = '1'
        $lock.Dispose(); $lock = $null # die Sperre nimmt sich der neue Aufruf selbst
        & $PowerShell -NoProfile -ExecutionPolicy Bypass -File $Self $Action ($names_ -join ',')
        exit $LASTEXITCODE
    }
    switch ($Action) {
        'menue' { $isGood = Show-Menu }
        'installieren' { $isGood = Install-All $names_ }
        'aktualisieren' {
            $wanted = if ($names_.Count) { $names_ } else { @($Programs.Keys | Where-Object { Test-Installed $_ }) }
            if (@($wanted).Count -eq 0) { throw 'Es ist noch nichts installiert.' }
            $isGood = Install-All $wanted
        }
        'suchen' { foreach ($id in $Programs.Keys) { if ((Test-Installed $id) -and -not (Find-Update $id)) { $isGood = $false } }; if (-not $isGood) { Say 'Nicht überall ließ sich nachsehen.' } }
        'wunsch' {
            foreach ($id in $Programs.Keys) {
                $word = Get-Wish $id
                if (-not (Test-Installed $id)) { continue }
                if ($word -ceq 'aktualisieren') { if (-not (Install-Program $id)) { $isGood = $false } } elseif ($word -ceq 'suchen') { $null = Find-Update $id }
            }
        }
        'reparieren' { $null = $_ } # ist oben schon geschehen
        'entfernen' { foreach ($id in $names_) { Remove-Program $id } }
        'kanal' { if ($names_.Count -ne 1 -or $names_[0] -notin 'beta', 'stabil') { throw 'beta oder stabil?' }; [IO.File]::WriteAllText((Join-Path $State 'kanal'), $names_[0]); Say "Kanal: $($names_[0])" }
        'schluessel' { if ($env:DP_TOKEN) { Save-Token $env:DP_TOKEN } else { Read-Token } }
        default { throw "Unbekannt: $Action. Möglich sind menue, installieren, aktualisieren, suchen, liste, entfernen, kanal, schluessel." }
    }
} catch {
    Write-Warning $_.Exception.Message
    $isGood = $false
} finally {
    if ($lock) { $lock.Dispose() }
}
exit $(if ($isGood) { 0 } else { 1 })
