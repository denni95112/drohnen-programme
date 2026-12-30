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
function Start-It([string]$file, [string[]]$words) { $out = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $file @words 2>&1 | ForEach-Object { "$_" } | Out-String; Write-Host $out; $script:code = $LASTEXITCODE; return $out }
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
$self = "$env:ProgramFiles\Drohnen-Programme\Drohnen-Programme.ps1"; $state = "$env:ProgramData\Drohnen-Programme"
try {
    Write-Host '== Versionen'
    . $first nur-laden
    Set-StrictMode -Off
    foreach ($case in @('0.3.0-beta.2', '0.3.0-beta.1', $true), @('0.3.0-beta.10', '0.3.0-beta.9', $true), @('0.3.0', '0.3.0-beta.9', $true), @('0.3.0-beta.1', '0.3.0', $false), @('0.3.0', '0.3.0', $false), @('0.10.0', '0.9.9', $true)) { Test-Same "$($case[0]) nach $($case[1])" (Test-Newer $case[0] $case[1]) $case[2] }

    Write-Host '== Ohne Schlüssel'
    $out = Start-It $first 'installieren', 'flugzeit'; Test-Same 'schlägt fehl' $code 1; Test-Has 'sagt warum' ($out -replace '\s+', ' ') 'der Zugang fehlt'
    $env:DP_TOKEN = 'geheim'; $null = Start-It $first 'schluessel'; $env:DP_TOKEN = $null
    Test-Same 'nur Administratoren lesen den Schlüssel' (@((Get-Acl "$state\geheim\token").Access | Where-Object { $_.IdentityReference -notmatch 'SYSTEM|Administrators' }).Count) 0
    Test-Same 'niemand sonst schreibt in den Ordner' (@((Get-Acl $state).Access | Where-Object { $_.IdentityReference -notmatch 'SYSTEM|Administrators' -and $_.FileSystemRights -match 'Write|Modify|FullControl|Create' }).Count) 0

    Write-Host '== Installieren'
    $null = Start-It $first 'installieren', 'flugzeit,landsuche'; Test-Same 'zwei Programme' $code 0
    Test-Same 'Flugzeit läuft' (Get-Version 5080) $flug; Test-Same 'Land-Suche läuft' (Get-Version 5110) $land
    Test-Same 'Dienst ohne besondere Rechte' (Get-CimInstance Win32_Service -Filter "Name='Landsuche'").StartName 'NT AUTHORITY\LocalService'
    Test-Same 'Aufgaben' (@(Get-ScheduledTask -TaskName 'Drohnen-Programme*').Count) 2
    Test-Same 'Firewall' (@(Get-NetFirewallRule -DisplayName 'Land-Suche').Count) 1

    Write-Host '== Suche auf der Seite'
    $null = Send-It Post 'setup' @{ password = 'Testpasswort' }
    Test-Same 'nichts Neues' (Send-It Get 'update').available ''
    Add-Release 'land-suche' $new
    $null = Send-It Post 'update' @{ action = 'suchen' }
    Test-Same 'Wunsch ist notiert' (Test-Path "$env:ProgramFiles\Drohnen-Programme\Landsuche\daten\update-wunsch") $true
    $null = Start-It $self 'wunsch'
    $update = Send-It Get 'update'; Test-Same 'neue Version gefunden' $update.available $new; Test-Has 'Umlaute' $update.notes ([string][char]0x201E + 'Gr' + [char]0xF6 + [char]0xDF + 'er')
    $null = Send-It Put 'search' @{ place = @(53.4, 7.3); latest = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds() - 3600; what = 'child' }
    Test-Has 'nicht während einer Suche' (Send-It Post 'update' @{ action = 'aktualisieren' }) 'eine Suche'
    $null = Send-It Delete 'search'
    $null = Send-It Put 'settings' @{ maxDistance = 7700 }

    Write-Host '== Aktualisieren mit dem Knopf'
    $null = Send-It Post 'update' @{ action = 'aktualisieren' }
    $null = Start-It $self 'wunsch'; Test-Same 'gelungen' $code 0
    Test-Same 'neue Version läuft' (Get-Version 5110) $new
    Test-Same 'Einstellungen sind noch da' (Send-It Get 'settings').maxDistance 7700
    Test-Same 'auf der Seite' (Send-It Get 'update').state 'done'
    Test-Same 'Sicherung' (@(Get-ChildItem "$state\sicherung" -Filter 'landsuche-*').Count) 1

    Write-Host '== Eigener Port bleibt'
    $settings = "$env:ProgramFiles\Drohnen-Programme\Flugzeit\appsettings.json"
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
    Test-Same 'Daten sind noch da' (Test-Path "$env:ProgramFiles\Drohnen-Programme\Landsuche\daten\landsuche.sqlite") $true
    $null = Start-It $self 'installieren', 'landsuche'; Test-Same 'wieder da mit den alten Einstellungen' (Send-It Get 'settings').maxDistance 7700
    $null = Start-It $self 'liste'
} finally { Stop-Process -Id $server.Id -ErrorAction SilentlyContinue }
if ($bad) { Write-Host "$bad Fehler."; exit 1 }
Write-Host 'Alles in Ordnung.'
exit 0
