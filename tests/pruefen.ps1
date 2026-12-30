# Spielt alles auf einem Windows-Rechner durch, den man danach wegwerfen kann (GitHub-Runner): pruefen.ps1 <Ordner mit Paketen>
param([string]$Packages)
$ErrorActionPreference = 'Stop'; $ProgressPreference = 'SilentlyContinue'
$here = Split-Path $PSScriptRoot; $new = '9.0.0-beta.1'
$env:DP_API = 'http://127.0.0.1:5200'
$repos = Join-Path $env:TEMP 'dp-repos'; $null = New-Item -ItemType Directory -Force $repos
$script:bad = 0
function Test-Same($what, $is, $should) { if ("$is" -ceq "$should") { Write-Host "ok    $what" } else { Write-Host "FEHLT ${what}: '$is' statt '$should'"; $script:bad++ } }
function Test-Has($what, $text, $part) { if ("$text".Contains($part)) { Write-Host "ok    $what" } else { Write-Host "FEHLT ${what}: '$part' steht nicht in: $text"; $script:bad++ } }
function Add-Release($repo, $version) { $null = New-Item -ItemType Directory -Force "$repos\$repo"; Copy-Item -Recurse "$Packages\$repo\$version" "$repos\$repo\$version" }
# So startet es auch die Aufgabe: Windows PowerShell 5.1
function Start-It([string]$file, [string[]]$words) { $out = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $file @words 2>&1 | ForEach-Object { "$_" } | Out-String; $script:code = $LASTEXITCODE; Write-Host $out; $null = Disable-ScheduledTask 'Drohnen-Programme Wunsch' -ErrorAction SilentlyContinue; return $out }
function Get-Version($port) { try { (Invoke-RestMethod -TimeoutSec 5 "http://localhost:$port/api/session").version } catch { '' } }
$web = New-Object Microsoft.PowerShell.Commands.WebRequestSession
function Send-It($method, $path, $body = $null) {
    $options = @{ Method = $method; Uri = "http://localhost:5110/api/$path"; WebSession = $web; Headers = @{ 'X-Requested-With' = 'x' }; UseBasicParsing = $true; ContentType = 'application/json' }
    if ($null -ne $body) { $options.Body = ($body | ConvertTo-Json) }
    try { return Invoke-RestMethod @options } catch { return "$($_.ErrorDetails.Message)$($_.Exception.Message)" }
}

$flug = (Get-ChildItem "$Packages\drohnen-flugzeit-kalkulation" -Directory | Where-Object Name -NotLike '9*').Name
$land = (Get-ChildItem "$Packages\land-suche" -Directory | Where-Object Name -NotLike '9*').Name
Add-Release 'drohnen-flugzeit-kalkulation' $flug; Add-Release 'land-suche' $land
$server = Start-Process -PassThru -NoNewWindow python "`"$here\tests\github.py`" 5200 `"$repos`" geheim"
Start-Sleep 3
$first = Join-Path $env:TEMP 'start\Drohnen-Programme.ps1'; $null = New-Item -ItemType Directory -Force (Split-Path $first); Copy-Item "$here\Drohnen-Programme.ps1" $first
$top = "$env:ProgramFiles\Drohnen-Programme"; $state = "$top\Verwaltung"; $self = "$state\Drohnen-Programme.ps1"
# Rechte, die weder SYSTEM noch Administratoren gehören
function Get-Others($path, $what = '.') { @((Get-Acl $path).Access | Where-Object { $_.IdentityReference -notmatch 'SYSTEM|Administrators|TrustedInstaller|CREATOR' -and $_.FileSystemRights -match $what }) }
# Zieht den Stecker an einer bestimmten Stelle, startet neu und sieht nach, was übrig ist
function Test-Plug($step, $version, $message) {
    $env:DP_STECKER = $step; $null = Start-It $self 'aktualisieren', 'landsuche'; $env:DP_STECKER = $null
    Test-Same "$step`: Merkzettel liegt da" (Test-Path "$state\laufend\landsuche") $true
    $null = Start-It $self 'reparieren'
    $good = $false; for ($i = 0; $i -lt 40 -and -not $good; $i++) { $good = (Get-Version 5110) -eq $version; if (-not $good) { Start-Sleep 1 } }
    Test-Same "$step`: Version" (Get-Version 5110) $version
    Test-Same "$step`: Einstellungen" (Send-It Get 'settings').maxDistance 7700
    Test-Same "$step`: Reste" (@(Get-ChildItem $top -Directory; Get-ChildItem "$top\Daten" -Directory; Get-ChildItem "$state\laufend") | Where-Object { $_.Name -match '\.(neu|alt|auspacken|kaputt|wieder)$|^landsuche$' -and $_.FullName -notmatch 'Landsuche$' } | Measure-Object).Count 0
}
try {
    Write-Host '== Versionen'
    . $first nur-laden
    Set-StrictMode -Off
    foreach ($case in @('0.3.0-beta.2', '0.3.0-beta.1', $true), @('0.3.0-beta.10', '0.3.0-beta.9', $true), @('0.3.0', '0.3.0-beta.9', $true), @('0.3.0-beta.1', '0.3.0', $false), @('0.3.0', '0.3.0', $false), @('0.10.0', '0.9.9', $true)) { Test-Same "$($case[0]) nach $($case[1])" (Test-Newer $case[0] $case[1]) $case[2] }

    Write-Host '== Ohne Schlüssel'
    $out = Start-It $first 'installieren', 'flugzeit'; Test-Same 'schlägt fehl' $code 1; Test-Has 'sagt warum' ($out -replace '\s+', ' ') 'fehlt der Zugangsschl'
    $env:DP_TOKEN = 'geheim'; $null = Start-It $first 'schluessel'; $env:DP_TOKEN = $null
    Test-Same 'nur Administratoren lesen den Schlüssel' (Get-Others "$state\geheim\token").Count 0
    Test-Same 'niemand sonst schreibt in die Verwaltung' (Get-Others $state 'Write|Modify|FullControl|Create').Count 0

    Write-Host '== Von Hand eingerichtet und übernommen'
    $byHand = 'C:\Landsuche alt'; $build = Join-Path $env:TEMP 'hand'; Expand-Archive "$Packages\land-suche\$land\landsuche-$land-win-x64.zip" $build
    Move-Item "$build\landsuche-$land-win-x64" $byHand
    $null = New-Service -Name Landsuche -BinaryPathName "`"$byHand\Landsuche.exe`"" -DisplayName 'Land-Suche' -StartupType Automatic
    Start-Service Landsuche; for ($i = 0; $i -lt 40 -and -not (Get-Version 5110); $i++) { Start-Sleep 1 }
    $null = Send-It Post 'setup' @{ password = 'Testpasswort' }; $null = Send-It Put 'settings' @{ maxDistance = 6600 }
    $null = Send-It Put 'search' @{ place = @(53.4, 7.3); latest = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds() - 3600; what = 'child' }
    $null = Start-It $first 'installieren', 'landsuche'; Test-Same 'nicht während einer Suche' $code 1
    Test-Has 'Dienst ist noch der alte' (Get-CimInstance Win32_Service -Filter "Name='Landsuche'").PathName $byHand
    $null = Send-It Delete 'search'
    $env:DP_STECKER = 'getauscht'; $null = Start-It $first 'installieren', 'landsuche'; $env:DP_STECKER = $null
    $null = Start-It $self 'reparieren'; for ($i = 0; $i -lt 40 -and -not (Get-Version 5110); $i++) { Start-Sleep 1 }
    Test-Has 'Stecker gezogen: wieder der alte' (Get-CimInstance Win32_Service -Filter "Name='Landsuche'").PathName $byHand
    Test-Same 'mit seinen Einstellungen' (Send-It Get 'settings').maxDistance 6600
    $null = New-Item -ItemType Directory -Force "$top\Daten\Landsuche"; Set-Content "$top\Daten\Landsuche\frueher.txt" 'x'
    $null = Start-It $first 'installieren', 'landsuche'; Test-Same 'übernommen' $code 0
    Test-Same 'frühere Daten liegen daneben' (@(Get-ChildItem "$top\Daten\Landsuche.vor-*\frueher.txt").Count) 1
    Test-Has 'läuft am neuen Ort' (Get-CimInstance Win32_Service -Filter "Name='Landsuche'").PathName "$top\Landsuche\Landsuche.exe"
    Test-Same 'Einstellungen sind mitgekommen' (Send-It Get 'settings').maxDistance 6600
    Test-Same 'alter Ordner ist unberührt' (Test-Path "$byHand\daten\landsuche.sqlite") $true
    $null = Start-It $self 'entfernen', 'landsuche'; Remove-Item -Recurse -Force "$top\Daten\Landsuche"; Remove-Item -Recurse -Force $byHand

    Write-Host '== Stecker beim ersten Installieren'
    $env:DP_STECKER = 'getauscht'; $null = Start-It $first 'installieren', 'landsuche'; $env:DP_STECKER = $null
    $null = Start-It $self 'reparieren'; Test-Same 'nichts Halbes bleibt' (Test-Path "$top\Landsuche") $false

    Write-Host '== Installieren'
    $null = Start-It $first 'installieren', 'flugzeit,landsuche'; Test-Same 'zwei Programme' $code 0
    Test-Same 'Flugzeit läuft' (Get-Version 5080) $flug; Test-Same 'Land-Suche läuft' (Get-Version 5110) $land
    Test-Same 'Dienst ohne besondere Rechte' (Get-CimInstance Win32_Service -Filter "Name='Landsuche'").StartName 'NT AUTHORITY\LocalService'
    Test-Same 'Aufgaben' (@(Get-ScheduledTask -TaskName 'Drohnen-Programme*').Count) 3
    $log = & icacls.exe "$top\Daten\Landsuche" | Out-String; Test-Same 'Benutzer lesen keine Daten' ($log -match 'BUILTIN\\Users') $false
    Test-Same 'Dienst schreibt nicht in sein Programm' (Get-Others "$top\Landsuche\Landsuche.exe" 'Write|Modify|FullControl').Count 0
    Test-Same 'Firewall' (@(Get-NetFirewallRule -DisplayName 'Land-Suche').Count) 1

    Write-Host '== Suche auf der Seite'
    $null = Send-It Post 'setup' @{ password = 'Testpasswort' }
    Test-Same 'nichts Neues' (Send-It Get 'update').available ''
    Add-Release 'land-suche' $new
    $null = Send-It Post 'update' @{ action = 'suchen' }
    Test-Same 'Wunsch ist notiert' (Test-Path "$top\Daten\Landsuche\update-wunsch") $true
    $null = Start-It $self 'wunsch'
    $update = Send-It Get 'update'; Test-Same 'neue Version gefunden' $update.available $new; Test-Has 'Umlaute' $update.notes ([string][char]0x201E + 'Gr' + [char]0xF6 + [char]0xDF + 'er')
    $null = Send-It Put 'search' @{ place = @(53.4, 7.3); latest = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds() - 3600; what = 'child' }
    Test-Has 'nicht während einer Suche' (Send-It Post 'update' @{ action = 'aktualisieren' }) '422'
    $null = Send-It Delete 'search'
    $null = Send-It Put 'settings' @{ maxDistance = 7700 }


    Write-Host '== Stecker gezogen'
    foreach ($step in 'gemerkt', 'gesichert', 'weg', 'getauscht', 'laeuft') { Test-Plug $step $land }
    Test-Same 'auf der Seite' (Send-It Get 'update').state 'failed'

    Write-Host '== Alter Wunsch, Verknüpfung'
    $wish = "$top\Daten\Landsuche\update-wunsch"
    [IO.File]::WriteAllText($wish, 'aktualisieren'); Write-Host "Datei: $([IO.File]::Exists($wish)) $(Test-Path $wish)"; Get-ChildItem -Force (Split-Path $wish) | Out-String | Write-Host; Get-ScheduledTask 'Drohnen*' | Out-String | Write-Host
    [IO.File]::SetLastWriteTimeUtc($wish, [DateTime]::UtcNow.AddHours(-9))
    $null = Start-It $self 'wunsch'; Test-Same 'von gestern zählt nicht' (Get-Version 5110) $land
    $private = Join-Path $env:TEMP 'fremd'; $null = New-Item -ItemType Directory $private; Set-Content "$private\wichtig.txt" 'x'
    $null = & cmd.exe /c mklink /J "$top\Daten\Landsuche\update-wunsch" $private
    $null = Start-It $self 'wunsch'; Test-Same 'fremder Ordner ist noch da' (Test-Path "$private\wichtig.txt") $true
    $null = & cmd.exe /c mklink /J "$top\Daten\Landsuche\fremd" $private

    Write-Host '== Aktualisieren mit dem Knopf'
    $null = Send-It Post 'update' @{ action = 'aktualisieren' }
    $null = Start-It $self 'wunsch'; Test-Same 'gelungen' $code 0
    Test-Same 'neue Version läuft' (Get-Version 5110) $new
    Test-Same 'Einstellungen sind noch da' (Send-It Get 'settings').maxDistance 7700
    Test-Same 'auf der Seite' (Send-It Get 'update').state 'done'
    $saved = @(Get-ChildItem "$state\sicherung" -Filter 'landsuche-*'); Test-Same 'Sicherungen: höchstens drei' ($saved.Count -in 1..3) $true
    Add-Type -AssemblyName System.IO.Compression.FileSystem; $zip = [IO.Compression.ZipFile]::OpenRead($saved[-1].FullName); Test-Same 'Fremdes ist nicht dabei' (@($zip.Entries | Where-Object { $_.FullName -match 'wichtig' }).Count) 0; $zip.Dispose()

    Write-Host '== Eigener Port bleibt'
    $settings = "$top\Flugzeit\appsettings.json"
    [IO.File]::WriteAllText($settings, ([IO.File]::ReadAllText($settings) -replace '5080', '6080')); Restart-Service Flugzeit
    Add-Release 'drohnen-flugzeit-kalkulation' $new
    $null = Start-It $self 'aktualisieren', 'flugzeit'; Test-Same 'auf dem eigenen Port' (Get-Version 6080) $new

    Write-Host '== Kaputte Version'
    $broken = "$repos\land-suche\9.0.0-beta.2"; $null = New-Item -ItemType Directory $broken
    $build = Join-Path $env:TEMP 'bau'; Expand-Archive "$Packages\land-suche\$new\landsuche-$new-win-x64.zip" $build
    Rename-Item "$build\landsuche-$new-win-x64" 'landsuche-9.0.0-beta.2-win-x64'; Set-Content "$build\landsuche-9.0.0-beta.2-win-x64\VERSION" '9.0.0-beta.2'
    Copy-Item -Force "$env:SystemRoot\System32\where.exe" "$build\landsuche-9.0.0-beta.2-win-x64\Landsuche.exe"
    Compress-Archive "$build\landsuche-9.0.0-beta.2-win-x64" "$broken\landsuche-9.0.0-beta.2-win-x64.zip"
    [IO.File]::WriteAllText("$broken\SHA256SUMS.txt", "$((Get-FileHash "$broken\landsuche-9.0.0-beta.2-win-x64.zip").Hash.ToLower())  landsuche-9.0.0-beta.2-win-x64.zip`n")
    $out = Start-It $self 'aktualisieren', 'landsuche'; Test-Same 'schlägt fehl' $code 1; Test-Has 'sagt was ist' ($out -replace '\s+', ' ') 'Die vorige Version läuft wieder'
    Test-Same 'alte Version läuft' (Get-Version 5110) $new
    Test-Same 'Einstellungen gerettet' (Send-It Get 'settings').maxDistance 7700
    Test-Same 'auf der Seite' (Send-It Get 'update').state 'failed'
    Test-Same 'Rechte der zurückgeholten Daten' ((& icacls.exe "$top\Daten\Landsuche" | Out-String) -match 'NT SERVICE\\Landsuche:.*\(M\)') $true
    Test-Same 'die anderen Dienste kommen nicht daran' ((& icacls.exe "$top\Daten\Landsuche" /T | Out-String) -match 'LOCAL SERVICE') $false
    foreach ($step in 'daten', 'zurueck') { Test-Plug $step $new }

    Write-Host '== Beschädigtes Paket'
    Add-Content "$broken\landsuche-9.0.0-beta.2-win-x64.zip" 'x'
    $out = Start-It $self 'aktualisieren', 'landsuche'; Test-Has 'wird nicht benutzt' ($out -replace '\s+', ' ') 'beschädigt'; Test-Same 'läuft weiter' (Get-Version 5110) $new
    Remove-Item -Recurse $broken

    Write-Host '== Aufgabe von Windows'
    Start-ScheduledTask 'Drohnen-Programme suchen'; Start-Sleep 5
    for ($i = 0; $i -lt 60 -and (Get-ScheduledTask 'Drohnen-Programme suchen').State -eq 'Running'; $i++) { Start-Sleep 2 }
    Test-Same 'läuft durch' ((Get-ScheduledTaskInfo 'Drohnen-Programme suchen').LastTaskResult -in 0, 1) $true # 1: der echte Server kennt den Testschlüssel nicht

    Write-Host '== Entfernen'
    $null = Start-It $self 'entfernen', 'landsuche'
    Test-Same 'Dienst ist weg' (@(Get-Service Landsuche -ErrorAction SilentlyContinue).Count) 0
    Test-Same 'Daten sind noch da' (Test-Path "$top\Daten\Landsuche\landsuche.sqlite") $true
    $null = Start-It $self 'installieren', 'landsuche'; for ($i = 0; $i -lt 20 -and -not (Get-Version 5110); $i++) { Start-Sleep 1 }; Test-Same 'wieder da mit den alten Einstellungen' (Send-It Get 'settings').maxDistance 7700
    $null = Start-It $self 'liste'

    Write-Host '== Abgelaufener Schlüssel, öffentliche Repositories'
    Stop-Process -Id $server.Id; $server = Start-Process -PassThru -NoNewWindow python "`"$here\tests\github.py`" 5200 `"$repos`" `"`" abgelaufen"; Start-Sleep 3
    $null = Start-It $self 'suchen'; Test-Same 'geht trotzdem' $code 0

    Write-Host '== Neues Installationsprogramm'
    $next = "$repos\drohnen-programme\9.1.0-beta.1"; $null = New-Item -ItemType Directory $next
    $text = [IO.File]::ReadAllText($first).Replace("`$ScriptVersion = '", "`$ScriptVersion = '9.1.0-beta.1' # "); [IO.File]::WriteAllText("$next\Drohnen-Programme.ps1", $text, (New-Object Text.UTF8Encoding($true)))
    [IO.File]::WriteAllText("$next\SHA256SUMS.txt", "$((Get-FileHash "$next\Drohnen-Programme.ps1").Hash.ToLower())  Drohnen-Programme.ps1`n")
    $out = Start-It $self 'aktualisieren'; Test-Has 'holt sich die neue Fassung' ($out -replace '\s+', ' ') 'jetzt Version 9.1.0-beta.1'; Test-Same 'und läuft damit' $code 0
    $null = Start-It $first 'installieren', 'landsuche'; Test-Has 'die alte Datei ersetzt sie nicht' ([IO.File]::ReadAllText($self)) "'9.1.0-beta.1'"

    Write-Host '== Zum Doppelklicken'
    Copy-Item "$here\Drohnen-Programme.bat" (Split-Path $first); $env:DP_OHNE_PAUSE = '1'
    $out = & cmd.exe /c "`"$(Split-Path $first)\Drohnen-Programme.bat`" kanal stabil" | Out-String; Test-Has 'mit Angaben' $out 'Kanal: stabil'
    $out = & cmd.exe /c "`"$(Split-Path $first)\Drohnen-Programme.bat`" erhoeht kanal beta" | Out-String; Test-Has 'nach der Frage von Windows' $out 'Kanal: beta'
    # Die Frage von Windows in einem Ordner, wie ihn ein zweiter Download anlegt. Beim ersten Aufruf fehlen angeblich die Rechte
    $odd = Join-Path $env:TEMP 'a (1) & b'; $null = New-Item -ItemType Directory $odd; Copy-Item $self $odd
    [IO.File]::WriteAllText("$odd\Drohnen-Programme.bat", [IO.File]::ReadAllText("$here\Drohnen-Programme.bat").Replace('"%SystemRoot%\System32\fltmc.exe" >nul 2>&1', 'if "%~1"=="erhoeht" (ver >nul) else (where.exe >nul 2>&1)'))
    Push-Location $odd; $null = & cmd.exe /c "Drohnen-Programme.bat kanal stabil"; Pop-Location
    for ($i = 0; $i -lt 40 -and [IO.File]::ReadAllText("$state\kanal") -ne 'stabil'; $i++) { Start-Sleep 1 }
    Test-Same 'mit Klammern im Ordner' ([IO.File]::ReadAllText("$state\kanal")) 'stabil'
    Start-Sleep 3; $null = Start-It $self 'kanal', 'beta'
    $out = & cmd.exe /c "echo q| `"$(Split-Path $first)\Drohnen-Programme.bat`"" | Out-String; Test-Has 'Menü' $out 'Welche Programme'
} finally { Stop-Process -Id $server.Id -ErrorAction SilentlyContinue }
if ($bad) { Write-Host "$bad Fehler."; exit 1 }
Write-Host 'Alles in Ordnung.'
exit 0
