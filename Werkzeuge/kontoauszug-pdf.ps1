# Kontoauszug-PDF (LUKB, Raiffeisen) -> Buchungen
# Wird vom Kurs-Helfer geladen (Import in der App: PDF in das Import-Feld ziehen).
# Von Hand:  powershell -File kontoauszug-pdf.ps1 -Pdf "C:\...\Auszug.pdf"   (gibt eine CSV Datum;Betrag;Text aus)
#
# Vorzeichen: aus der Saldo-Differenz zur Vorzeile (die PDFs zeigen nur den Betrag ohne Vorzeichen).
# Kontrolle: Jede Buchung muss zur Saldo-Differenz passen und der Endsaldo des Auszugs muss stimmen.
# Raiffeisen E-Banking-Ausdruck (ohne Saldo): Vorzeichen aus der Spalte, Kontrolle mit den Umsatz-Summen (seit 03.12.2026).
param([string]$Pdf, [string]$Bank)

if (-not ('PdfText' -as [type])) { Add-Type -Path (Join-Path $PSScriptRoot 'PdfText.cs') -ReferencedAssemblies System.IO.Compression }
$script:amtRe = "^-?\d{1,3}(?:'\d{3})*\.\d{2}$"
function ToNum($s) { [double]::Parse(($s -replace "'", ''), [Globalization.CultureInfo]::InvariantCulture) }

function Get-PdfLines($pdf) {
  $items = [PdfText]::Extract($pdf)
  $out = @()
  foreach ($g in ($items | Group-Object P)) {
    $rows = New-Object System.Collections.ArrayList
    foreach ($it in ($g.Group | Sort-Object Y -Descending)) {
      $last = if ($rows.Count) { $rows[$rows.Count-1] } else { $null }
      if ($last -and [math]::Abs($last.Y - $it.Y) -lt 2.5) { $last.Items.Add($it) | Out-Null }
      else { $rows.Add([pscustomobject]@{ P = [int]$g.Name; Y = $it.Y; Items = (New-Object System.Collections.ArrayList) }) | Out-Null; $rows[$rows.Count-1].Items.Add($it) | Out-Null }
    }
    foreach ($r in $rows) { $r.Items = @($r.Items | Sort-Object X); $out += $r }
  }
  return $out
}

function Parse-StatementLines($lines, $bank) {
  $all = ($lines | ForEach-Object { ($_.Items | ForEach-Object { $_.S }) -join ' ' }) -join "`n"
  $per = [regex]::Match($all, '(\d{2})\.(\d{2})\.(\d{4})\s*-\s*(\d{2})\.(\d{2})\.(\d{4})')
  $sy = [int]$per.Groups[3].Value; $sm = [int]$per.Groups[2].Value; $ey = [int]$per.Groups[6].Value
  $dateRe = if ($bank -eq 'LUKB') { '^(\d{2})\.(\d{2})\.$' } else { '^(\d{2})\.(\d{2})\.(\d{2})$' }
  $bookings = New-Object System.Collections.ArrayList
  $saldo = $null; $cur = $null; $endSaldo = $null
  foreach ($ln in $lines) {
    $first = $ln.Items | Where-Object { $_.X -ge 50 } | Select-Object -First 1
    if (-not $first) { continue }
    $texts = @($ln.Items | Where-Object { $_.X -ge 80 -and $_.X -lt 380 -and $_.S.Trim() -notmatch $script:amtRe } | ForEach-Object { $_.S.Trim() })
    $nums = @($ln.Items | Where-Object { $_.X -ge 250 -and $_.S.Trim() -match $script:amtRe })
    $joined = ($ln.Items | ForEach-Object { $_.S }) -join ' '
    if ($joined -match 'Saldovortrag') { $saldo = ToNum (($nums | Sort-Object X | Select-Object -Last 1).S.Trim()); $cur = $null; continue }
    if ($joined -match '^\s*(Saldo per|Saldo zu Ihren Gunsten|Saldo zu Ihren Lasten)') { if ($nums.Count) { $endSaldo = ToNum (($nums | Sort-Object X | Select-Object -Last 1).S.Trim()) }; $cur = $null; continue }
    if ($joined -match '^\s*(Umsatz|Übertrag)') { $cur = $null; continue }
    $dm = if ($first.X -lt 75) { [regex]::Match($first.S.Trim(), $dateRe) } else { $null }
    if ($dm -and $dm.Success -and $nums.Count -ge 2) {
      $d = [int]$dm.Groups[1].Value; $m = [int]$dm.Groups[2].Value
      $y = if ($bank -eq 'LUKB') { if ($sy -lt $ey -and $m -ge $sm) { $sy } else { $ey } } else { 2000 + [int]$dm.Groups[3].Value }
      $sorted = @($nums | Sort-Object X)
      $newSaldo = ToNum $sorted[-1].S.Trim(); $amt = ToNum $sorted[0].S.Trim()
      $delta = if ($saldo -ne $null) { [math]::Round($newSaldo - $saldo, 2) } else { $null }
      $signed = if ($delta -ne $null) { $delta } else { -$amt }
      $title = ($texts -join ' ') -replace '\s*/\s*\d{6,}\s*$', ''
      $cur = [pscustomobject]@{ D = ('{0:0000}-{1:00}-{2:00}' -f $y, $m, $d); A = $signed; Amt = $amt; Ok = ($delta -eq $null -or [math]::Abs([math]::Abs($delta) - $amt) -lt 0.006); Title = $title.Trim(); Det = (New-Object System.Collections.ArrayList) }
      $bookings.Add($cur) | Out-Null
      $saldo = $newSaldo
      continue
    }
    if ($cur -and $texts.Count -and $nums.Count -eq 0 -and $first.X -lt 380) { $cur.Det.Add(($texts -join ' ')) | Out-Null }
  }
  return [pscustomobject]@{ Bookings = $bookings; End = $endSaldo; Saldo = $saldo }
}

# Raiffeisen E-Banking-Ausdruck ("Kontoauszug (Buchungsdatum vom … bis …)", unten "Druckdatum"): ohne Saldo-Spalte,
# Datum mit vierstelligem Jahr. Vorzeichen aus der Spalte (Belastung/Gutschrift), Kontrolle mit den Umsatz-Summen am Ende.
function Test-RaiffeisenDruck($lines) {
  $head = ($lines | Select-Object -First 40 | ForEach-Object { ($_.Items | ForEach-Object { $_.S }) -join ' ' }) -join "`n"
  return ($head -match 'Buchungsdatum\s+vom\s+\d{2}\.\d{2}\.\d{4}\s+bis\s+\d{2}\.\d{2}\.\d{4}')   # \s: im PDF teils geschützte Leerzeichen
}
function Parse-DruckLines($lines) {
  $bookings = New-Object System.Collections.ArrayList
  $cur = $null; $mid = $null; $belX = $null; $page = $null; $inTable = $false
  $sumOut = 0.0; $sumIn = 0.0; $totOut = $null; $totIn = $null
  foreach ($ln in $lines) {
    if ($ln.P -ne $page) { $page = $ln.P; $inTable = $false }      # Seitenkopf bis zur Spaltenzeile überspringen
    $joined = ($ln.Items | ForEach-Object { $_.S }) -join ' '
    $bel = $ln.Items | Where-Object { $_.S.Trim() -eq 'Belastung' } | Select-Object -First 1
    $gut = $ln.Items | Where-Object { $_.S.Trim() -eq 'Gutschrift' } | Select-Object -First 1
    if ($bel -and $gut) { $belX = $bel.X; $mid = ($bel.X + $gut.X) / 2; $inTable = $true; continue }
    if (-not $inTable) { continue }
    if ($joined -match 'Alle Angaben erfolgen ohne|Druckdatum:') { $inTable = $false; continue }   # Seitenfuss
    $nums = @($ln.Items | Where-Object { $_.X -ge 250 -and $_.X -lt 480 -and $_.S.Trim() -match $script:amtRe })
    if ($joined -match '^\s*Umsatz\b') {
      foreach ($n in $nums) { if ($n.X -lt $mid) { $totOut = ToNum $n.S.Trim() } else { $totIn = ToNum $n.S.Trim() } }
      $cur = $null; continue
    }
    $texts = @($ln.Items | Where-Object { $_.X -ge 80 -and $_.X -lt $belX -and $_.S.Trim() -notmatch $script:amtRe } | ForEach-Object { $_.S.Trim() })
    $first = $ln.Items | Select-Object -First 1
    $dm = if ($first.X -lt 100) { [regex]::Match($first.S.Trim(), '^(\d{2})\.(\d{2})\.(\d{4})$') } else { $null }
    if ($dm -and $dm.Success -and $nums.Count -ge 1) {
      $n = $nums[0]; $amt = ToNum $n.S.Trim(); $credit = $n.X -ge $mid
      if ($credit) { $sumIn += $amt } else { $sumOut += $amt }
      $cur = [pscustomobject]@{ D = ('{0}-{1}-{2}' -f $dm.Groups[3].Value, $dm.Groups[2].Value, $dm.Groups[1].Value); A = $(if ($credit) { $amt } else { -$amt }); Amt = $amt; Ok = $true; Title = ($texts -join ' ').Trim(); Det = (New-Object System.Collections.ArrayList) }
      $bookings.Add($cur) | Out-Null
      continue
    }
    if ($cur -and $texts.Count) {
      $t = (($texts -join ' ') -replace ',?\s*Visa Debit-Nr\.?$', '').Trim()     # "Rudolfs Weihnacht, Visa Debit-Nr." -> Händler bleibt
      if ($t -and $t -notmatch '^\d{2}\.\d{2}\.\d{4}, \d{2}:\d{2}$' -and $t -notmatch '^\d{6}x+\d{4}$' -and $t -notmatch 'Bezug an Nicht-Raiffeisen|^\(\d+\. Bezug von') { $cur.Det.Add($t) | Out-Null }
    }
  }
  $ok = ($totOut -ne $null -and $totIn -ne $null -and [math]::Abs($totOut - $sumOut) -lt 0.006 -and [math]::Abs($totIn - $sumIn) -lt 0.006)
  return [pscustomobject]@{ Bookings = $bookings; SumOk = $ok }
}

function Make-BookingText($b) {
  $det = @($b.Det)
  $cur = ($det | ForEach-Object { if ($_ -match '^(?:Betrag:\s*)?([A-Z]{3})\s+[\d'',.]+') { $matches[1] } } | Where-Object { $_ -ne 'CHF' } | Select-Object -First 1)
  $keep = @($det | Where-Object { $_ -notmatch 'Karten-Nr|Transaktionsdatum|Visa Debit-Nr|Wechselkurs|Kursdatum|^Betrag:|^inkl\. Geb|^\+?\d[\d ]{6,}$|^\d{2}\.\d{2}\.\d{2} / |^Switzerland$|^Lithuania$|^Postfach|^\d{4,5} [A-ZÄÖÜa-zäöü]|- - Info - -|^Zahlbar durch' })
  $merchant = ($det | Where-Object { $_ -match '^Bezugsort:\s*(.+)$' } | ForEach-Object { $matches[1] } | Select-Object -First 1)
  $t = $b.Title
  if ($merchant) { $t = "$t $merchant" } elseif ($keep.Count) { $t = "$t " + (($keep | Select-Object -First 3) -join ' · ') }
  $iban = ($det | Where-Object { $_ -match '^[A-Z]{2}\d{2}[ \dA-Z]{10,}$' } | Select-Object -First 1); if ($iban) { $t = ($t -replace [regex]::Escape($iban), '') + " · IBAN " + ($iban -replace '\s','') }
  if ($cur) { $t = "$t [$cur]" }
  return ($t -replace '\s+', ' ').Trim()
}

# Ein PDF lesen. Bank: 'LUKB' oder 'Raiffeisen' (leer = aus dem Inhalt erkennen)
function Convert-StatementPdf([string]$path, [string]$bank) {
  $lines = Get-PdfLines $path
  if (-not $bank) {
    $all = ($lines | Select-Object -First 80 | ForEach-Object { ($_.Items | ForEach-Object { $_.S }) -join ' ' }) -join ' '
    if ($all -match 'Raiffeisen') { $bank = 'Raiffeisen' } elseif ($all -match 'Luzerner Kantonalbank|LUKB') { $bank = 'LUKB' } else { $bank = '' }
  }
  if (-not $bank) { throw 'Bank nicht erkannt (nur LUKB- und Raiffeisen-Auszuege)' }
  if ($bank -eq 'Raiffeisen' -and (Test-RaiffeisenDruck $lines)) {
    $dr = Parse-DruckLines $lines
    $rows = @($dr.Bookings | ForEach-Object { [pscustomobject]@{ d = $_.D; a = [math]::Round([double]$_.A, 2); t = (Make-BookingText $_); ok = $true } })
    return [pscustomobject]@{ bank = $bank; rows = $rows; bad = 0; endOk = $dr.SumOk; end = $null; saldo = $null }
  }
  $st = Parse-StatementLines $lines $bank
  $rows = @($st.Bookings | ForEach-Object { [pscustomobject]@{ d = $_.D; a = [math]::Round([double]$_.A, 2); t = (Make-BookingText $_); ok = [bool]$_.Ok } })
  $endOk = ($st.End -eq $null) -or ([math]::Abs($st.End - $st.Saldo) -lt 0.006)
  return [pscustomobject]@{ bank = $bank; rows = $rows; bad = @($rows | Where-Object { -not $_.ok }).Count; endOk = $endOk; end = $st.End; saldo = $st.Saldo }
}

if ($Pdf) {
  $r = Convert-StatementPdf $Pdf $Bank
  $inv = [Globalization.CultureInfo]::InvariantCulture
  'Datum;Betrag;Text'
  foreach ($x in $r.rows) { '{0};{1};"{2}"' -f $x.d, ([double]$x.a).ToString('0.00', $inv), ($x.t -replace '"', '""') }
  [Console]::Error.WriteLine("$($r.bank): $($r.rows.Count) Buchungen, Endsaldo $(if ($r.endOk) { 'ok' } else { 'FALSCH' }), Abweichungen $($r.bad)")
}
