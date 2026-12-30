<#
Installiert und aktualisiert die Drohnen-Programme unter Windows 10 und 11.

  Drohnen-Programme.bat doppelklicken                              Menü
  Drohnen-Programme.ps1 installieren flugzeit,drift                ohne Menü
  Drohnen-Programme.ps1 aktualisieren | suchen | liste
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
# Nur Administratoren dürfen hier schreiben: Das Skript läuft später mit allen Rechten
$Home_ = Join-Path $env:ProgramFiles 'Drohnen-Programme'
$State = Join-Path $env:ProgramData 'Drohnen-Programme'
$Self = Join-Path $Home_ 'Drohnen-Programme.ps1'

$Programs = [ordered]@{
    flugzeit  = @{ Name = 'Drohnen Flugzeit Kalkulation'; Repo = 'drohnen-flugzeit-kalkulation'; Port = 5080; Exe = 'Flugzeit'; Rule = 'Drohnen Flugzeit Kalkulation'; Text = 'Wann muss die Drohne umkehren?' }
    drift     = @{ Name = 'Gewässer-Drift'; Repo = 'gewaesser-drift'; Port = 5090; Exe = 'Drift'; Rule = 'Gewaesser-Drift'; Text = 'Wo treibt jemand im Wasser? (Ostfriesland)' }
    abgesucht = @{ Name = 'Abgesucht-Karte'; Repo = 'abgesucht-karte'; Port = 5100; Exe = 'Abgesucht'; Rule = 'Abgesucht-Karte'; Text = 'Was haben die Kameras schon gesehen?' }
    landsuche = @{ Name = 'Land-Suche'; Repo = 'land-suche'; Port = 5110; Exe = 'Landsuche'; Rule = 'Land-Suche'; Text = 'Wo wird an Land gesucht, welche Busse und Bahnen?' }
}

function Say([string]$text) { Write-Host $text }

# Der Ordner des Dienstes. Auch einer, der früher von Hand eingerichtet wurde
function Get-Folder([string]$id) {
    $exe = $Programs[$id].Exe
    $service = Get-CimInstance Win32_Service -Filter "Name='$exe'" -ErrorAction SilentlyContinue
    if ($service -and $service.PathName -match '^"?(.+)\\[^\\"]+\.exe') { return $Matches[1] }
    return $null
}
function Test-Installed([string]$id) { $folder = Get-Folder $id; return [bool]($folder -and (Test-Path -LiteralPath (Join-Path $folder "$($Programs[$id].Exe).exe"))) }

function Get-Port([string]$folder, [int]$usual) {
    $file = Join-Path $folder 'appsettings.json'
    if ((Test-Path -LiteralPath $file) -and [IO.File]::ReadAllText($file) -match '"Urls"\s*:\s*"[^"]*:(\d+)') { return [int]$Matches[1] }
    return $usual
}

function Get-InstalledVersion([string]$id) {
    $folder = Get-Folder $id
    if (-not $folder) { return '' }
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
function Get-Headers([string]$accept) {
    $headers = @{ Accept = $accept; 'X-GitHub-Api-Version' = '2022-11-28'; 'User-Agent' = 'drohnen-programme' }
    $file = Join-Path $State 'geheim\token'
    $token = if ($env:DP_TOKEN) { $env:DP_TOKEN } elseif (Test-Path $file) { [IO.File]::ReadAllText($file).Trim() } else { '' }
    if ($token) { $headers.Authorization = "Bearer $token" }
    return $headers
}

# Neueste Version dieses Kanals. Entwürfe zählen nie, Betas nur im Kanal beta
function Get-Newest([string]$repo) {
    try { $all = Invoke-RestMethod -UseBasicParsing -TimeoutSec 60 -Headers (Get-Headers 'application/vnd.github+json') "$Api/repos/$Owner/$repo/releases?per_page=50" }
    catch { throw 'GitHub ist nicht erreichbar, oder der Zugang fehlt.' }
    $best = $null
    foreach ($release in @($all)) {
        if (-not $release -or $release.draft -or ($release.prerelease -and (Get-Channel) -eq 'stabil')) { continue }
        if ($release.tag_name -notmatch '^\d+\.\d+\.\d+(-[0-9A-Za-z.]+)?$') { continue }
        if (-not $best -or (Test-Newer $release.tag_name $best.tag_name)) { $best = $release }
    }
    if (-not $best) { throw "Es gibt noch keine Version$(if ((Get-Channel) -eq 'stabil') { ' ohne Beta' })." }
    return $best
}

function Save-Asset($release, [string]$name, [string]$target) {
    $asset = @($release.assets | Where-Object { $_.name -eq $name })
    if ($asset.Count -ne 1) { throw "Das Paket $name fehlt im Release." }
    Invoke-WebRequest -UseBasicParsing -TimeoutSec 1800 -Headers (Get-Headers 'application/octet-stream') -OutFile $target $asset[0].url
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
    [IO.File]::WriteAllText("$file.neu", ($status | ConvertTo-Json), (New-Object Text.UTF8Encoding($false)))
    Move-Item -Force "$file.neu" $file
}

function Find-Update([string]$id) {
    try { Set-Status $id 'ready' '' (Get-Newest $Programs[$id].Repo); return $true } catch { Set-Status $id 'ready' $_.Exception.Message; return $false }
}

# ---- Installieren und aktualisieren ----
function Test-Running([int]$port) {
    for ($i = 0; $i -lt 60; $i++) {
        try { $null = Invoke-RestMethod -UseBasicParsing -TimeoutSec 3 "http://localhost:$port/api/session"; return $true } catch { Start-Sleep 1 }
    }
    return $false
}

function Stop-Program([string]$id) {
    $exe = $Programs[$id].Exe
    $service = Get-Service $exe -ErrorAction SilentlyContinue
    if (-not $service) { return }
    if ($service.Status -ne 'Stopped') { Stop-Service $exe -Force -ErrorAction SilentlyContinue }
    try { $service.WaitForStatus('Stopped', [TimeSpan]::FromSeconds(40)) } catch { throw 'Der Dienst lässt sich nicht beenden. Es ist nichts geändert.' }
    Start-Sleep 1 # Windows gibt die Dateien erst danach frei
}

function Save-Backup([string]$id, [string]$folder, [string]$version) {
    $data = Join-Path $folder 'daten'
    if (-not (Test-Path -LiteralPath $data)) { return $null }
    $target = Join-Path $State 'sicherung'
    $file = Join-Path $target "$id-$(if ($version) { $version } else { 'unbekannt' })-$(Get-Date -Format yyyyMMdd-HHmmss).zip"
    # Ohne Fahrplan: Der lässt sich wieder laden und ist groß
    $items = @(Get-ChildItem -LiteralPath $data -Force | Where-Object { $_.Name -notlike 'fahrplan*' -and $_.Name -notlike 'update-wunsch*' })
    if ($items.Count -eq 0) { return $null }
    Compress-Archive -LiteralPath $items.FullName -DestinationPath $file
    Get-ChildItem $target -Filter "$id-*.zip" | Sort-Object LastWriteTime -Descending | Select-Object -Skip 3 | Remove-Item -Force
    return $file
}

function Register-Program([string]$id, [string]$folder) {
    $p = $Programs[$id]; $exe = Join-Path $folder "$($p.Exe).exe"
    $data = Join-Path $folder 'daten'
    $null = New-Item -ItemType Directory -Force $data
    # Der Dienst läuft ohne besondere Rechte und darf nur in den Ordner "daten" schreiben
    $null = & icacls.exe $folder /grant '*S-1-5-19:(OI)(CI)RX' /Q
    $null = & icacls.exe $data /grant '*S-1-5-19:(OI)(CI)M' /T /Q
    if (-not (Get-Service $p.Exe -ErrorAction SilentlyContinue)) {
        $null = New-Service -Name $p.Exe -BinaryPathName "`"$exe`"" -DisplayName $p.Rule -StartupType Automatic
        $null = & sc.exe config $p.Exe start= delayed-auto obj= 'NT AUTHORITY\LocalService'
        if ($LASTEXITCODE -ne 0) { throw 'Der Dienst ließ sich nicht einrichten.' }
        $null = & sc.exe failure $p.Exe reset= 86400 actions= restart/5000/restart/15000/restart/60000
    }
    # Andere Rechner im selben Netz dürfen die Seite öffnen
    $null = & netsh.exe advfirewall firewall delete rule name="$($p.Rule)"
    $null = & netsh.exe advfirewall firewall add rule name="$($p.Rule)" dir=in action=allow protocol=TCP program="$exe" remoteip=localsubnet profile=any
}

function Install-Program([string]$id) {
    $p = $Programs[$id]; $folder = Get-Folder $id; $isUpdate = Test-Installed $id
    $work = $null; $isStopped = $false; $release = $null
    try {
        $release = Get-Newest $p.Repo
        $version = $release.tag_name; $old = if ($isUpdate) { Get-InstalledVersion $id } else { '' }
        if ($isUpdate -and -not (Test-Newer $version $old)) { Say "$($p.Name) ist aktuell ($old)."; Set-Status $id 'ready' '' $release; return $true }
        Say "$($p.Name) $version wird geladen..."
        if ($isUpdate) { Set-Status $id 'running' "Version $version wird geladen." $release }
        $work = Join-Path $State "laden\$id"
        if (Test-Path $work) { Remove-Item -Recurse -Force $work }
        $null = New-Item -ItemType Directory -Force $work
        $zip = Get-Checked $release "$id-$version-win-x64.zip" $work
        Expand-Archive -LiteralPath $zip -DestinationPath $work
        $new = Join-Path $work "$id-$version-win-x64"
        if (-not (Test-Path (Join-Path $new "$($p.Exe).exe"))) { throw 'Das Paket ist unvollständig. Es ist nichts geändert.' }

        if (-not $folder) { $folder = Join-Path $Home_ $p.Exe }
        $before = Join-Path $work 'vorher'
        $backup = $null
        $port = Get-Port $folder $p.Port
        if ($isUpdate) {
            Set-Status $id 'running' "Version $version wird installiert." $release
            Stop-Program $id
            $isStopped = $true
            $backup = Save-Backup $id $folder $old
            $null = New-Item -ItemType Directory $before
            Get-ChildItem -LiteralPath $folder -Force | Where-Object { $_.Name -ne 'daten' } | Copy-Item -Destination $before -Recurse -Force
        }
        try {
            $null = New-Item -ItemType Directory -Force $folder
            Get-ChildItem -LiteralPath $folder -Force | Where-Object { $_.Name -ne 'daten' } | Remove-Item -Recurse -Force
            Get-ChildItem -LiteralPath $new -Force | Copy-Item -Destination $folder -Recurse -Force
            # Ein eigener Port bleibt
            $settings = Join-Path $folder 'appsettings.json'
            [IO.File]::WriteAllText($settings, ([IO.File]::ReadAllText($settings) -replace '("Urls"\s*:\s*"[^"]*:)\d+', "`${1}$port"), (New-Object Text.UTF8Encoding($false)))
            Register-Program $id $folder
            Start-Service $p.Exe
            if (-not (Test-Running $port)) { throw 'keine Antwort' }
        } catch {
            if (-not $isUpdate) { throw "$($p.Name) startet nicht ($($_.Exception.Message)). Einzelheiten stehen in der Ereignisanzeige unter Anwendung, Quelle .NET Runtime." }
            # Zurück: altes Programm mit den Daten von vorher
            Stop-Program $id
            Get-ChildItem -LiteralPath $folder -Force | Where-Object { $_.Name -ne 'daten' } | Remove-Item -Recurse -Force
            Get-ChildItem -LiteralPath $before -Force | Copy-Item -Destination $folder -Recurse -Force
            if ($backup) {
                $data = Join-Path $folder 'daten'
                Get-ChildItem -LiteralPath $data -Force | Where-Object { $_.Name -notlike 'fahrplan*' } | Remove-Item -Recurse -Force
                Expand-Archive -LiteralPath $backup -DestinationPath $data -Force
            }
            Register-Program $id $folder
            Start-Service $p.Exe
            if (Test-Running $port) { throw "Version $version startet nicht. Die vorige Version läuft wieder, die Daten sind unverändert." }
            throw "Weder die neue noch die vorige Version startet. Einzelheiten stehen in der Ereignisanzeige. Sicherung: $backup"
        }
        $isStopped = $false
        Set-Status $id 'done' "Version $version ist installiert." $release
        Say "$($p.Name) $version läuft: http://localhost:$port, im Netzwerk http://$($env:COMPUTERNAME):$port"
        return $true
    } catch {
        $text = $_.Exception.Message
        if ($isStopped) { try { Start-Service $p.Exe } catch { $text += ' Der Dienst ist beendet.' } }
        Write-Warning "$($p.Name): $text"
        if (Test-Installed $id) { Set-Status $id 'failed' $text }
        return $false
    } finally {
        if ($work -and (Test-Path $work)) { Remove-Item -Recurse -Force $work -ErrorAction SilentlyContinue }
    }
}

function Remove-Program([string]$id) {
    $p = $Programs[$id]; $folder = Get-Folder $id
    if (-not $folder) { Say "$($p.Name) ist nicht installiert."; return }
    Stop-Program $id
    $null = & sc.exe delete $p.Exe
    $null = & netsh.exe advfirewall firewall delete rule name="$($p.Rule)"
    Get-ChildItem -LiteralPath $folder -Force | Where-Object { $_.Name -ne 'daten' } | Remove-Item -Recurse -Force
    Remove-Item (Join-Path $State "status\$id.json") -ErrorAction SilentlyContinue
    Say "$($p.Name) ist entfernt. Einstellungen und Daten liegen noch in $folder\daten."
}

# ---- Tägliche Suche und der Knopf auf der Seite ----
function Initialize-State {
    foreach ($folder in $State, (Join-Path $State 'status'), (Join-Path $State 'sicherung'), (Join-Path $State 'laden'), (Join-Path $State 'geheim'), $Home_) { $null = New-Item -ItemType Directory -Force $folder }
    # Unter ProgramData darf sonst jeder Dateien anlegen. Sicherungen und Schlüssel gehen nur Administratoren etwas an
    $null = & icacls.exe $State /inheritance:r /grant '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-544:(OI)(CI)F' '*S-1-5-32-545:(OI)(CI)RX' '*S-1-5-19:(OI)(CI)RX' /Q
    foreach ($folder in 'sicherung', 'geheim', 'laden') { $null = & icacls.exe (Join-Path $State $folder) /inheritance:r /grant '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-544:(OI)(CI)F' /Q }
    if ($LASTEXITCODE -ne 0) { throw 'Die Rechte ließen sich nicht setzen.' }
}

function Register-Tasks {
    if ($PSCommandPath -and $PSCommandPath -ne $Self) { Copy-Item -Force -LiteralPath $PSCommandPath $Self }
    $user = New-ScheduledTaskPrincipal -UserId 'S-1-5-18' -LogonType ServiceAccount -RunLevel Highest
    $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable -MultipleInstances IgnoreNew -ExecutionTimeLimit (New-TimeSpan -Hours 2)
    $start = New-ScheduledTaskTrigger -AtStartup; $start.Delay = 'PT5M'
    $run = { param($word) New-ScheduledTaskAction -Execute "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -Argument "-NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$Self`" $word" }
    $null = Register-ScheduledTask -Force -TaskName 'Drohnen-Programme suchen' -Principal $user -Settings $settings -Action (& $run 'suchen') -Trigger $start, (New-ScheduledTaskTrigger -Daily -At '04:10')
    $often = New-ScheduledTaskTrigger -Once -At (Get-Date).AddMinutes(1) -RepetitionInterval (New-TimeSpan -Minutes 2)
    $null = Register-ScheduledTask -Force -TaskName 'Drohnen-Programme Wunsch' -Principal $user -Settings $settings -Action (& $run 'wunsch') -Trigger $often
}

# Den Ordner darf das Programm beschreiben, darum zählt nur ein bekanntes Wort in einer einfachen Datei
function Get-Wish([string]$id) {
    $folder = Get-Folder $id
    if (-not $folder) { return '' }
    $file = Join-Path $folder 'daten\update-wunsch'
    $item = Get-Item -LiteralPath $file -Force -ErrorAction SilentlyContinue
    if (-not $item) { return '' }
    $word = ''
    if (-not $item.PSIsContainer -and -not ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -and $item.Length -lt 20) { $word = [IO.File]::ReadAllText($file).Trim() }
    Remove-Item -LiteralPath $file -Force -Recurse
    return $word
}

function Update-Self {
    try {
        $release = Get-Newest 'drohnen-programme'
        if (-not (Test-Newer $release.tag_name $ScriptVersion)) { return $false }
        $work = Join-Path $State 'laden\selbst'
        $null = New-Item -ItemType Directory -Force $work
        $file = Get-Checked $release 'Drohnen-Programme.ps1' $work
        Copy-Item -Force $file $Self
        Remove-Item -Recurse -Force $work
        Say "Das Installationsprogramm ist jetzt Version $($release.tag_name)."
        return $true
    } catch { return $false }
}

function Save-Token([string]$token) {
    $file = Join-Path $State 'geheim\token'
    if (-not $token) { Remove-Item $file -ErrorAction SilentlyContinue; Say 'Kein Schlüssel gespeichert.'; return }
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
    # Ein Fehler bei einem Programm hält die anderen nicht auf
    foreach ($id in $ids) { if (-not (Install-Program $id)) { $isGood = $false } }
    Register-Tasks
    if ($isGood) { Say 'Fertig. Im Browser öffnen, ein Passwort festlegen und unter "Einstellungen" UAV-BOS eintragen.' } else { Say 'Nicht alles hat geklappt, siehe oben.' }
    return $isGood
}

function Show-List {
    Say "Installationsprogramm $ScriptVersion, Kanal: $(Get-Channel)"
    foreach ($id in $Programs.Keys) {
        $p = $Programs[$id]
        if (Test-Installed $id) { Say ('  {0,-10} {1,-30} {2,-14} http://localhost:{3} ({4})' -f $id, $p.Name, (Get-InstalledVersion $id), (Get-Port (Get-Folder $id) $p.Port), (Get-Service $p.Exe).Status) }
        else { Say ('  {0,-10} {1,-30} nicht installiert' -f $id, $p.Name) }
    }
}

function Show-Menu {
    try { $null = Get-Newest $Programs.flugzeit.Repo } catch { if ($_.Exception.Message -like 'GitHub*') { Read-Token; $null = Get-Newest $Programs.flugzeit.Repo } }
    $ids = @($Programs.Keys); $chosen = @{}
    foreach ($id in $ids) { $chosen[$id] = Test-Installed $id }
    while ($true) {
        Say ''
        Say 'Welche Programme sollen auf diesem Rechner laufen?'
        for ($i = 0; $i -lt $ids.Count; $i++) {
            $id = $ids[$i]; $has = if (Test-Installed $id) { " [$(Get-InstalledVersion $id)]" } else { '' }
            Say ('  {0} [{1}] {2}: {3}{4}' -f ($i + 1), $(if ($chosen[$id]) { 'x' } else { ' ' }), $Programs[$id].Name, $Programs[$id].Text, $has)
        }
        $answer = (Read-Host 'Nummer wählt an oder ab, Eingabe installiert, q bricht ab').Trim()
        if ($answer -eq 'q') { Say 'Abgebrochen, es ist nichts geändert.'; return $true }
        if ($answer -eq '') { break }
        foreach ($number in $answer.Split(' ,')) { if ($number -match '^[1-4]$') { $id = $ids[[int]$number - 1]; $chosen[$id] = -not $chosen[$id] } }
    }
    $wanted = @($ids | Where-Object { $chosen[$_] })
    if ($wanted.Count -eq 0) { Say 'Nichts gewählt, es ist nichts geändert.'; return $true }
    return Install-All $wanted
}

# Zum Prüfen der einzelnen Teile
if ($Action -eq 'nur-laden') { return }

$names_ = @($Names | ForEach-Object { $_ -split '[,\s]+' } | Where-Object { $_ })
if ($Action -eq 'liste') { Show-List; exit 0 }
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) { Write-Warning 'Bitte mit der rechten Maustaste "Als Administrator ausführen".'; exit 1 }

$lock = New-Object Threading.Mutex($false, 'Global\Drohnen-Programme')
# Der Wunsch kommt alle zwei Minuten wieder, die anderen warten
$wait = if ($Action -eq 'wunsch') { 0 } else { 600000 }
try { $isMine = $lock.WaitOne($wait) } catch [Threading.AbandonedMutexException] { $isMine = $true }
if (-not $isMine) { if ($Action -eq 'wunsch') { exit 0 }; Write-Warning 'Es läuft schon eine Installation.'; exit 1 }
$isGood = $true
try {
    Initialize-State
    if ($Action -in 'installieren', 'entfernen' -and $names_.Count -eq 0) { throw "Welche Programme? $($Programs.Keys -join ', ')" }
    if ($Action -in 'installieren', 'aktualisieren', 'entfernen') { foreach ($id in $names_) { if (-not $Programs.Contains($id)) { throw "'$id' gibt es nicht. Bekannt sind: $($Programs.Keys -join ', ')" } } }
    switch ($Action) {
        'menue' { $isGood = Show-Menu }
        'installieren' { $isGood = Install-All $names_ }
        'aktualisieren' {
            if (-not $env:DP_FRESH -and (Update-Self)) {
                $env:DP_FRESH = '1'
                $lock.ReleaseMutex(); $isMine = $false
                & "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -File $Self aktualisieren ($names_ -join ',')
                $isGood = $LASTEXITCODE -eq 0
            } else {
                $wanted = if ($names_.Count) { $names_ } else { @($Programs.Keys | Where-Object { Test-Installed $_ }) }
                if (@($wanted).Count -eq 0) { throw 'Es ist noch nichts installiert.' }
                $isGood = Install-All $wanted
            }
        }
        'suchen' { foreach ($id in $Programs.Keys) { if ((Test-Installed $id) -and -not (Find-Update $id)) { $isGood = $false } }; if (-not $isGood) { Say 'Nicht überall ließ sich nachsehen.' } }
        'wunsch' {
            foreach ($id in $Programs.Keys) {
                switch -CaseSensitive (Get-Wish $id) { 'aktualisieren' { $isGood = Install-Program $id } 'suchen' { $null = Find-Update $id } }
            }
        }
        'entfernen' { foreach ($id in $names_) { Remove-Program $id } }
        'kanal' { if ($names_.Count -ne 1 -or $names_[0] -notin 'beta', 'stabil') { throw 'beta oder stabil?' }; [IO.File]::WriteAllText((Join-Path $State 'kanal'), $names_[0]); Say "Kanal: $($names_[0])" }
        'schluessel' { if ($env:DP_TOKEN) { Save-Token $env:DP_TOKEN } else { Read-Token } }
        default { throw "Unbekannt: $Action. Möglich sind menue, installieren, aktualisieren, suchen, liste, entfernen, kanal, schluessel." }
    }
} catch {
    Write-Warning $_.Exception.Message
    $isGood = $false
} finally {
    if ($isMine) { $lock.ReleaseMutex() }
}
exit $(if ($isGood) { 0 } else { 1 })
