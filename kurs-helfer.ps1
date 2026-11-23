# Kurs-Helfer fuer index.html (MaxMon)
# - zeigt die Seite unter http://localhost:8765/ an (nur auf diesem PC erreichbar)
# - holt Aktien-/ETF-Kurse und Dividenden bei Yahoo Finance
# - speichert alle Daten automatisch in vermoegen-daten.json (Sicherungen im Ordner Backups: Stand zu
#   Beginn jedes Tages, stuendliche Zwischenstaende im Unterordner Stunden, Stand vor dem Zuruecksetzen)
# - liest Kontoauszug-PDFs (LUKB, Raiffeisen) fuer den Import (Werkzeuge\kontoauszug-pdf.ps1)
# - meldet OneDrive-Konfliktkopien der Datendatei (z.B. vermoegen-daten-LAPTOP.json)
# Beenden: dieses Fenster schliessen.

param([switch]$NoBrowser)
$port = 8765
$root = $PSScriptRoot
$url  = "http://localhost:$port/"
$dataFile  = Join-Path $root 'vermoegen-daten.json'
$backupDir = Join-Path $root 'Backups'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$listener = New-Object System.Net.HttpListener
$listener.Prefixes.Add($url)
try { $listener.Start() }
catch {
  # laeuft schon -> nur Browser oeffnen
  Start-Process $url
  exit
}
Write-Host "Kurs-Helfer laeuft auf $url"
Write-Host "Daten werden gespeichert in: $dataFile"
Write-Host "Fenster offen lassen, solange du die Seite benutzt. Zum Beenden schliessen."
if (-not $NoBrowser) { Start-Process $url }

$ua = @{ 'User-Agent' = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64)' }
$utf8 = New-Object System.Text.UTF8Encoding $false

function Send($ctx, [int]$code, [string]$type, [byte[]]$bytes) {
  $ctx.Response.StatusCode = $code
  $ctx.Response.ContentType = $type
  $ctx.Response.Headers.Add('Cache-Control', 'no-store')
  $ctx.Response.OutputStream.Write($bytes, 0, $bytes.Length)
  $ctx.Response.Close()
}
function SendJson($ctx, $obj, [int]$code = 200) {
  $json = ConvertTo-Json $obj -Depth 6 -Compress
  Send $ctx $code 'application/json; charset=utf-8' ($utf8.GetBytes($json))
}

function Get-Quote([string]$sym) {
  $r = Invoke-RestMethod -Headers $ua -TimeoutSec 15 "https://query1.finance.yahoo.com/v8/finance/chart/$([Uri]::EscapeDataString($sym))?range=1y&interval=1mo&events=div"
  $res = $r.chart.result[0]
  $m = $res.meta
  $price = [double]$m.regularMarketPrice
  $cur = [string]$m.currency
  $div = 0.0
  if ($res.events -and $res.events.dividends) {
    foreach ($p in $res.events.dividends.PSObject.Properties) { $div += [double]$p.Value.amount }
  }
  # Unter-Einheiten (Pence, Agorot, Cent) umrechnen
  $f = 1
  switch -CaseSensitive ($cur) {
    'GBp' { $f = 100; $cur = 'GBP' }
    'GBX' { $f = 100; $cur = 'GBP' }
    'ILA' { $f = 100; $cur = 'ILS' }
    'ZAc' { $f = 100; $cur = 'ZAR' }
  }
  $name = $m.longName; if (-not $name) { $name = $m.shortName }
  return @{ price = $price / $f; currency = $cur.ToUpper(); name = $name; div12m = $div / $f }
}

# Schreibende Anfragen nur von der eigenen Seite (eigener Header + passender Origin)
function Test-PostAllowed($req) {
  if ($req.Headers['X-Vermoegen'] -ne '1') { return $false }
  $origin = [string]$req.Headers['Origin']
  if ($origin -and $origin -ne "http://localhost:$port" -and $origin -ne "http://127.0.0.1:$port") { return $false }
  return $true
}
# OneDrive legt bei gleichzeitigen Aenderungen Kopien an, z.B. "vermoegen-daten-LAPTOP.json"
function Get-ConflictCopies {
  @(Get-ChildItem $root -File -Filter 'vermoegen-daten*.json' | Where-Object { $_.Name -ne 'vermoegen-daten.json' -and $_.Name -match '^vermoegen-daten[\w\- ().]+\.json$' } |
    ForEach-Object { $t = ''; try { $t = [IO.File]::ReadAllText($_.FullName, $utf8) } catch {}
      @{ name = $_.Name; size = $_.Length; modified = $_.LastWriteTime.ToString('o'); savedAt = (Get-SavedAt $t); tx = (Count-Tx $t) } })
}
function Find-ConflictCopy([string]$name) {
  if ($name -notmatch '^vermoegen-daten[\w\- ().]+\.json$' -or $name -eq 'vermoegen-daten.json') { return $null }
  $f = Join-Path $root $name
  if (Test-Path -LiteralPath $f -PathType Leaf) { return $f } else { return $null }
}
function Count-Tx([string]$json) { return ([regex]::Matches($json, '"acc":')).Count }
# Version einer gespeicherten Datei = ihr savedAt (wird nur auf Gleichheit verglichen, Uhrzeiten spielen keine Rolle)
function Get-SavedAt([string]$json) { $m = [regex]::Match($json, '"savedAt":"([^"]*)"'); if ($m.Success) { return $m.Groups[1].Value } else { return '' } }
function Backup-Copy([string]$dest) {
  # Sicherung der BISHERIGEN Datei (nur einmal pro Zeitfenster); ein Fehler hier darf das Speichern nicht verhindern
  if (Test-Path $dest) { return }
  try { [IO.File]::Copy($dataFile, $dest, $false) } catch { Write-Host "Sicherung nicht moeglich: $dest ($($_.Exception.Message))" }
}
function Save-Data([string]$body, [bool]$allowShrink, $baseRev) {
  # Plausibilitaetspruefung ohne Groessenlimit (ConvertFrom-Json in PowerShell 5.1 bricht bei > 2 MB ab)
  $b = $body.Trim()
  if ($b.Length -lt 50 -or -not $b.StartsWith('{') -or -not $b.EndsWith('}') -or $b.IndexOf('"positions"') -lt 0) { throw 'ungueltige Daten' }
  if (-not (Test-Path $backupDir)) { New-Item -ItemType Directory $backupDir | Out-Null }
  $hourDir = Join-Path $backupDir 'Stunden'
  if (Test-Path $dataFile) {
    $oldText = [IO.File]::ReadAllText($dataFile, $utf8)
    # Schutz 1: Die Seite muss auf der aktuellen Datei-Version aufbauen. Sonst hat inzwischen ein anderes
    # Fenster oder Geraet gespeichert -> ablehnen, die Seite laedt dann den neueren Stand.
    # (Der Server bearbeitet eine Anfrage nach der anderen, Pruefen und Ersetzen sind darum nicht trennbar.)
    if ($null -ne $baseRev) {
      $base = if ($baseRev -eq 'none') { '' } else { [string]$baseRev }
      if ((Get-SavedAt $oldText) -ne $base) { throw 'VERALTET' }
    }
    # Schutz 2: ein altes Browserfenster darf nicht viele Buchungen auf einmal ueberschreiben
    if (-not $allowShrink) {
      $old = Count-Tx $oldText; $new = Count-Tx $b
      if ($old -gt 0 -and $new -lt $old - 20) { throw 'KONFLIKT' }
    }
    # Sicherungen der bisherigen Datei, BEVOR sie ersetzt wird:
    # Stand zu Beginn des Tages, stuendlicher Zwischenstand und Stand vor bewusstem Loeschen/Zuruecksetzen
    $now = Get-Date
    Backup-Copy (Join-Path $backupDir ('vermoegen-daten-' + $now.ToString('yyyy-MM-dd') + '.json'))
    if (-not (Test-Path $hourDir)) { New-Item -ItemType Directory $hourDir | Out-Null }
    Backup-Copy (Join-Path $hourDir ('vermoegen-daten-' + $now.ToString('yyyy-MM-dd_HH') + '.json'))
    if ($allowShrink) { Backup-Copy (Join-Path $backupDir ('vor-zuruecksetzen-' + $now.ToString('yyyy-MM-dd_HHmmss') + '.json')) }
  }
  $tmp = "$dataFile.tmp"
  [IO.File]::WriteAllText($tmp, $body, $utf8)
  # atomar ersetzen: die alte Datei bleibt erhalten, bis die neue komplett geschrieben ist
  # (mehrere Versuche, falls OneDrive die Datei gerade kurz sperrt)
  for ($try = 1; $try -le 5; $try++) {
    try {
      if (Test-Path $dataFile) { [IO.File]::Replace($tmp, $dataFile, [NullString]::Value) } else { [IO.File]::Move($tmp, $dataFile) }
      break
    } catch { if ($try -eq 5) { throw }; Start-Sleep -Milliseconds (300 * $try) }
  }
  # Aufraeumen: 30 Tages-, 48 Stunden- und 10 Zuruecksetz-Sicherungen behalten
  Get-ChildItem $backupDir -Filter 'vermoegen-daten-*.json' | Sort-Object Name -Descending | Select-Object -Skip 30 | Remove-Item -Force
  if (Test-Path $hourDir) { Get-ChildItem $hourDir -Filter 'vermoegen-daten-*.json' | Sort-Object Name -Descending | Select-Object -Skip 48 | Remove-Item -Force }
  Get-ChildItem $backupDir -Filter 'vor-zuruecksetzen-*.json' | Sort-Object Name -Descending | Select-Object -Skip 10 | Remove-Item -Force
}

while ($listener.IsListening) {
  try { $ctx = $listener.GetContext() } catch { break }
  try {
    $req = $ctx.Request
    # nur Anfragen von diesem PC selbst und an localhost:8765 zulassen
    if (-not $req.IsLocal) { SendJson $ctx @{ error = 'forbidden' } 403; continue }
    $hostHdr = [string]$req.Headers['Host']
    if ($hostHdr -ne "localhost:$port" -and $hostHdr -ne "127.0.0.1:$port") { SendJson $ctx @{ error = 'forbidden' } 403; continue }
    $path = $req.Url.AbsolutePath
    $q = $req.QueryString

    if ($path -eq '/' -or $path -eq '/index.html') {
      Send $ctx 200 'text/html; charset=utf-8' ([IO.File]::ReadAllBytes((Join-Path $root 'index.html')))
    }
    elseif ($path -eq '/api/ping') { SendJson $ctx @{ ok = $true; file = $dataFile; version = 2; conflicts = @(Get-ConflictCopies) } }
    elseif ($path -eq '/api/conflict' -and $req.HttpMethod -eq 'GET') {
      $f = Find-ConflictCopy ([string]$q['name'])
      if ($f) { Send $ctx 200 'application/json; charset=utf-8' ([IO.File]::ReadAllBytes($f)) } else { SendJson $ctx @{ error = 'nicht gefunden' } 404 }
    }
    elseif ($path -eq '/api/conflict-done' -and $req.HttpMethod -eq 'POST') {
      # Konfliktkopie erledigt: in Backups\Konfliktkopien verschieben (nicht loeschen)
      if (-not (Test-PostAllowed $req)) { SendJson $ctx @{ error = 'forbidden' } 403; continue }
      $f = Find-ConflictCopy ([string]$q['name'])
      if (-not $f) { SendJson $ctx @{ error = 'nicht gefunden' } 404; continue }
      $dir = Join-Path $backupDir 'Konfliktkopien'
      if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Force $dir | Out-Null }
      $dest = Join-Path $dir ((Get-Date).ToString('yyyy-MM-dd_HHmmss') + '_' + (Split-Path $f -Leaf))
      Move-Item -LiteralPath $f -Destination $dest
      SendJson $ctx @{ ok = $true; movedTo = $dest }
    }
    elseif ($path -eq '/api/pdf' -and $req.HttpMethod -eq 'POST') {
      # Kontoauszug-PDF lesen (LUKB, Raiffeisen) und die Buchungen zurueckgeben
      if (-not (Test-PostAllowed $req)) { SendJson $ctx @{ error = 'forbidden' } 403; continue }
      if ($req.ContentLength64 -gt 30MB) { SendJson $ctx @{ error = 'zu gross' } 413; continue }
      $ms = New-Object IO.MemoryStream; $req.InputStream.CopyTo($ms); $bytes = $ms.ToArray(); $ms.Dispose()
      if ($bytes.Length -lt 5 -or [Text.Encoding]::ASCII.GetString($bytes, 0, 5) -ne '%PDF-') { SendJson $ctx @{ error = 'Das ist keine PDF-Datei.' } 400; continue }
      $bank = [string]$q['bank']; if ($bank -notin @('', 'LUKB', 'Raiffeisen')) { $bank = '' }
      $tmpPdf = [IO.Path]::Combine([IO.Path]::GetTempPath(), 'vermoegen-' + [guid]::NewGuid().ToString('N') + '.pdf')
      try {
        [IO.File]::WriteAllBytes($tmpPdf, $bytes)
        if (-not (Get-Command Convert-StatementPdf -ErrorAction SilentlyContinue)) { . (Join-Path $root 'Werkzeuge\kontoauszug-pdf.ps1') }
        $r = Convert-StatementPdf $tmpPdf $bank
        SendJson $ctx @{ ok = $true; bank = $r.bank; rows = @($r.rows | ForEach-Object { @{ d = $_.d; a = $_.a; t = $_.t; ok = $_.ok } }); bad = $r.bad; endOk = $r.endOk; end = $r.end }
      } catch { SendJson $ctx @{ error = ('PDF konnte nicht gelesen werden: ' + $_.Exception.Message) } 422 }
      finally { Remove-Item -LiteralPath $tmpPdf -Force -ErrorAction SilentlyContinue }
    }
    elseif ($path -eq '/api/data' -and $req.HttpMethod -eq 'GET') {
      if (Test-Path $dataFile) { Send $ctx 200 'application/json; charset=utf-8' ([IO.File]::ReadAllBytes($dataFile)) }
      else { SendJson $ctx @{ missing = $true } 404 }
    }
    elseif ($path -eq '/api/data' -and $req.HttpMethod -eq 'POST') {
      # eigener Header erzwingt, dass nur die eigene Seite speichern kann
      if (-not (Test-PostAllowed $req)) { SendJson $ctx @{ error = 'forbidden' } 403; continue }
      if ($req.ContentLength64 -gt 30MB) { SendJson $ctx @{ error = 'zu gross' } 413; continue }
      $reader = New-Object System.IO.StreamReader($req.InputStream, [Text.Encoding]::UTF8)
      $body = $reader.ReadToEnd(); $reader.Close()
      # X-Base-Rev: Datei-Version, auf der die Seite aufbaut (fehlt bei aelteren Seiten -> keine Versionspruefung)
      try { Save-Data $body ($req.Headers['X-Allow-Shrink'] -eq '1') ($req.Headers['X-Base-Rev']) }
      catch {
        $msg = $_.Exception.Message
        if ($msg -eq 'KONFLIKT') { SendJson $ctx @{ error = 'konflikt' } 409; continue }
        elseif ($msg -eq 'VERALTET') { SendJson $ctx @{ error = 'veraltet' } 409; continue }
        else { throw }
      }
      SendJson $ctx @{ ok = $true; savedAt = (Get-Date).ToString('o') }
    }
    elseif ($path -eq '/api/search') {
      $term = [string]$q['q']
      if ($term -notmatch '^[A-Za-z0-9 .\-]{1,40}$') { SendJson $ctx @{ error = 'ungueltige Suche' }; continue }
      $r = Invoke-RestMethod -Headers $ua -TimeoutSec 15 "https://query2.finance.yahoo.com/v1/finance/search?q=$([Uri]::EscapeDataString($term))&quotesCount=8&newsCount=0"
      $list = @($r.quotes | Where-Object { $_.symbol } | ForEach-Object { @{ symbol = $_.symbol; exchange = $_.exchange; name = $(if ($_.longname) { $_.longname } else { $_.shortname }); type = $_.quoteType } })
      SendJson $ctx @{ quotes = $list }
    }
    elseif ($path -eq '/api/history') {
      # Monatsschlusskurse der letzten 10 Jahre (fuer den Vergleich mit dem MSCI World)
      $out = @{}
      foreach ($s in ([string]$q['s']).Split(',')) {
        $s = $s.Trim()
        if ($s -notmatch '^[A-Za-z0-9.\-^=]{1,25}$') { continue }
        try {
          $r = Invoke-RestMethod -Headers $ua -TimeoutSec 20 "https://query1.finance.yahoo.com/v8/finance/chart/$([Uri]::EscapeDataString($s))?range=10y&interval=1mo"
          $res = $r.chart.result[0]
          $ts = @($res.timestamp)
          $cl = $null
          if ($res.indicators.adjclose) { $cl = @($res.indicators.adjclose[0].adjclose) }
          if (-not $cl) { $cl = @($res.indicators.quote[0].close) }
          $pts = New-Object System.Collections.ArrayList
          for ($i = 0; $i -lt $ts.Count; $i++) { if ($cl[$i] -ne $null) { [void]$pts.Add(@([int64]$ts[$i], [double]$cl[$i])) } }
          $out[$s] = @{ points = $pts.ToArray() }
        } catch { $out[$s] = @{ error = 'nicht gefunden' } }
      }
      SendJson $ctx $out
    }
    elseif ($path -eq '/api/quote') {
      $out = @{}
      foreach ($s in ([string]$q['s']).Split(',')) {
        $s = $s.Trim()
        if ($s -notmatch '^[A-Za-z0-9.\-^=]{1,25}$') { continue }
        try { $out[$s] = Get-Quote $s } catch { $out[$s] = @{ error = 'nicht gefunden' } }
      }
      SendJson $ctx $out
    }
    else { Send $ctx 404 'text/plain' ($utf8.GetBytes('nicht gefunden')) }
  }
  catch {
    try { SendJson $ctx @{ error = $_.Exception.Message } 500 } catch {}
  }
}
