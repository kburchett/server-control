& {
$ErrorActionPreference = 'Stop'
Add-Type -A System.IO.Compression.FileSystem
if (-not $k -or -not $t) { throw 'Use the full command Claude gave you (it sets $k and $t).' }
if (-not $DLDST) { $DLDST = Join-Path $env:USERPROFILE 'Downloads' }
if (-not $DLWORK) { $DLWORK = 'C:\' }
$zip = Join-Path $DLWORK 'dl.zip'
Remove-Item $zip, (Join-Path $DLWORK 'dl.bin'), (Join-Path $DLWORK 'dl.part') -ea 0; Remove-Item (Join-Path $DLWORK 'dl-import') -Recurse -Force -ea 0
[Net.ServicePointManager]::SecurityProtocol = 3072
$wc = New-Object Net.WebClient; $wc.Headers['User-Agent'] = 'Mozilla/5.0'; $msg = $null
Write-Host "Waiting for the old server to send (run the send command there) ..."
for ($i = 0; $i -lt 720 -and -not $msg; $i++) {
  try { $msg = ($wc.DownloadString("https://ntfy.sh/$t/json?poll=1&since=all") -split "`n" | ? { $_ -match '"event":"message"' } | % { ($_ | ConvertFrom-Json).message } | Select -Last 1) } catch { }
  if (-not $msg) { Start-Sleep 10 }
}
if (-not $msg) { throw 'Nothing arrived within 2 hours.' }
$hash, $count, $bytes, $urls = $msg.Split('|'); $count = [int]$count; $bytes = [int64]$bytes
$aes = [Security.Cryptography.Aes]::Create(); $aes.Key = [Convert]::FromBase64String($k)
$sha = [Security.Cryptography.SHA256]::Create(); $o = [IO.File]::Create($zip); $part = Join-Path $DLWORK 'dl.part'
Write-Host "Downloading ..."
foreach ($u in $urls.Split(',')) {
  for ($try = 1; $try -le 4; $try++) {
    try {
      $dl = $u
      if ($u -match 'tmpfiles\.org') { $pg = $wc.DownloadString($u); $dl = [regex]::Match($pg, 'class="download" href="([^"]+)"').Groups[1].Value; if (-not $dl) { throw 'no link' } }
      $wc.DownloadFile($dl, $part); break
    } catch { if ($try -eq 4) { throw }; Start-Sleep 5 }
  }
  $b = [IO.File]::ReadAllBytes($part); Remove-Item $part
  $d = $aes.CreateDecryptor($aes.Key, $b[0..15]).TransformFinalBlock($b, 16, $b.Length - 16)
  [void]$sha.TransformBlock($d, 0, $d.Length, $null, 0); $o.Write($d, 0, $d.Length); Write-Host "  got $u"
}
$o.Close(); [void]$sha.TransformFinalBlock((New-Object byte[] 0), 0, 0)
if ((($sha.Hash | % { $_.ToString('X2') }) -join '') -ne $hash) { throw 'DOWNLOAD CORRUPT - hash mismatch. Run send again on the old server.' }
Write-Host "Extracting into $DLDST ..."
md $DLDST -ea 0 | Out-Null
$za = [IO.Compression.ZipFile]::OpenRead($zip); $man = @()
foreach ($e in $za.Entries) {
  $rel = $e.FullName.Replace('/', '\')
  if ($rel -eq '__manifest.txt') { $man = (New-Object IO.StreamReader($e.Open())).ReadToEnd() -split "`r?`n"; continue }
  $p = Join-Path $DLDST $rel
  if ($rel.EndsWith('\')) { md $p -ea 0 | Out-Null; continue }
  md (Split-Path $p) -ea 0 | Out-Null
  [IO.Compression.ZipFileExtensions]::ExtractToFile($e, $p, $true)
}
$za.Dispose()
$missing = @(); $n = 0; $total = 0
foreach ($l in $man) {
  if (-not $l -or $l -match '^(COUNT|BYTES)\|') { continue }
  $p = $l.Split('|'); $f = Join-Path $DLDST $p[0]
  if ((Test-Path -LiteralPath $f) -and ((Get-Item -LiteralPath $f -Force).Length -eq [int64]$p[1])) { $n++; $total += [int64]$p[1] } else { $missing += $p[0] }
}
if ($missing.Count -gt 0 -or $n -ne $count -or $total -ne $bytes) {
  Write-Host ("IMPORT PROBLEM: expected {0} files / {1:N0} bytes, found {2} / {3:N0}. Missing or wrong size:" -f $count, $bytes, $n, $total) -ForegroundColor Red
  $missing | % { Write-Host "  $_" }; Write-Host "The archive was kept at $zip. Send Claude a screenshot." -ForegroundColor Yellow
} else {
  Remove-Item $zip -ea 0
  Write-Host ("IMPORT OK: {0} files, {1:N0} bytes, all match." -f $n, $total) -ForegroundColor Green
}
}


