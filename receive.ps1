& {
$ErrorActionPreference = 'Stop'
if (-not $k -or -not $t) { throw 'Use the full command Claude gave you (it sets $k and $t).' }
if (-not $DLDST) { $DLDST = Join-Path $env:USERPROFILE 'Downloads' }
[Net.ServicePointManager]::SecurityProtocol = 3072
$wc = New-Object Net.WebClient; $wc.Headers['User-Agent'] = 'Mozilla/5.0'; $msg = $null
Write-Host "Waiting for the old server to send (run the send command there) ..."
for ($i = 0; $i -lt 720 -and -not $msg; $i++) {
  try { $msg = ($wc.DownloadString("https://ntfy.sh/$t/json?poll=1&since=all") -split "`n" | ? { $_ -match '"event":"message"' } | % { ($_ | ConvertFrom-Json).message } | Select -Last 1) } catch { }
  if (-not $msg) { Start-Sleep 10 }
}
if (-not $msg) { throw 'Nothing arrived within 2 hours.' }
$hash, $count, $bytes, $relay, $idl = $msg.Split('|'); $count = [int]$count; $bytes = [int64]$bytes; $ids = $idl.Split(',')
$aes = [Security.Cryptography.Aes]::Create(); $aes.Key = [Convert]::FromBase64String($k)
function Get-Piece($n) {
  $name = "p$n.bin"
  for ($try = 1; $try -le 4; $try++) {
    try {
      if ($relay -eq 'tmpfiles') {
        $u = "https://tmpfiles.org/dl/$($ids[$n])/$name"
        $dl = [regex]::Match($wc.DownloadString($u), 'class="download" href="([^"]+)"').Groups[1].Value; if (-not $dl) { throw 'no link' }
      } else { $dl = "https://filebin.net/$t/$name" }
      $b = $wc.DownloadData($dl)
      return $aes.CreateDecryptor($aes.Key, $b[0..15]).TransformFinalBlock($b, 16, $b.Length - 16)
    } catch { if ($try -eq 4) { throw "piece $n failed: $($_.Exception.Message)" }; Start-Sleep 5 }
  }
}
Write-Host "Reading the file list ..."
$man = [Text.Encoding]::UTF8.GetString((Get-Piece 0)) -split "`r?`n"
$entries = @(); foreach ($l in $man) { if ($l -and $l -notmatch '^(COUNT|BYTES)\|') { $p = $l.Split('|'); $entries += [pscustomobject]@{ Rel = $p[0]; Len = [int64]$p[1]; Path = (Join-Path $DLDST $p[0]) } } }
foreach ($e in $entries) { md (Split-Path $e.Path) -ea 0 | Out-Null; if ($e.Len -eq 0) { [IO.File]::Create($e.Path).Close() } }
$data = @($entries | ? { $_.Len -gt 0 }); $fi = 0; $cur = $null; $left = 0
$sha = [Security.Cryptography.SHA256]::Create(); $got = 0
Write-Host ("Receiving {0} files into {1} ..." -f $entries.Count, $DLDST)
for ($n = 1; $n -lt $ids.Count; $n++) {
  $d = Get-Piece $n; [void]$sha.TransformBlock($d, 0, $d.Length, $null, 0); $off = 0
  while ($off -lt $d.Length) {
    if (-not $cur) { $cur = [IO.File]::Create($data[$fi].Path); $left = $data[$fi].Len }
    $w = [int][Math]::Min($left, $d.Length - $off); $cur.Write($d, $off, $w); $off += $w; $left -= $w
    if ($left -eq 0) { $cur.Close(); $cur = $null; $fi++ }
  }
  $got += $d.Length; Write-Host ("  piece {0} / {1} ({2:N0} MB)" -f $n, ($ids.Count - 1), ($got/1MB))
}
if ($cur) { $cur.Close() }
[void]$sha.TransformFinalBlock((New-Object byte[] 0), 0, 0)
$okHash = ((($sha.Hash | % { $_.ToString('X2') }) -join '') -eq $hash)
$missing = @(); $nOk = 0; $total = 0
foreach ($e in $entries) { if ((Test-Path -LiteralPath $e.Path) -and ((Get-Item -LiteralPath $e.Path -Force).Length -eq $e.Len)) { $nOk++; $total += $e.Len } else { $missing += $e.Rel } }
if (-not $okHash -or $missing.Count -gt 0 -or $nOk -ne $count -or $total -ne $bytes) {
  Write-Host ("IMPORT PROBLEM: expected {0} files / {1:N0} bytes, found {2} / {3:N0}. Hash ok: {4}. Missing or wrong size:" -f $count, $bytes, $nOk, $total, $okHash) -ForegroundColor Red
  $missing | % { Write-Host "  $_" }; Write-Host "Send Claude a screenshot." -ForegroundColor Yellow
} else { Write-Host ("IMPORT OK: {0} files, {1:N0} bytes, all match." -f $nOk, $total) -ForegroundColor Green }
}
