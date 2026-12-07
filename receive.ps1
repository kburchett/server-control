$ErrorActionPreference = 'Stop'
Add-Type -A System.IO.Compression.FileSystem
if (-not $k -or -not $t) { throw 'Use the full command Claude gave you (it sets $k and $t).' }
if (-not $DST) { $DST = Join-Path $env:USERPROFILE 'Downloads' }
if (-not $W) { $W = 'C:\' }
$zip = Join-Path $W 'dl.zip'; $bin = Join-Path $W 'dl.bin'; $tmp = Join-Path $W 'dl-import'
Remove-Item $zip, $bin -ea 0; Remove-Item $tmp -Recurse -Force -ea 0
[Net.ServicePointManager]::SecurityProtocol = 3072
$wc = New-Object Net.WebClient; $msg = $null
Write-Host "Waiting for the old server to send (run the send command there) ..."
for ($i = 0; $i -lt 720 -and -not $msg; $i++) {
  try { $msg = ($wc.DownloadString("https://ntfy.sh/$t/json?poll=1&since=all") -split "`n" | ? { $_ -match '"event":"message"' } | % { ($_ | ConvertFrom-Json).message } | Select -Last 1) } catch { }
  if (-not $msg) { Start-Sleep 10 }
}
if (-not $msg) { throw 'Nothing arrived within 2 hours.' }
$hash, $count, $bytes, $urls = $msg.Split("|"); $count = [int]$count; $bytes = [int64]$bytes
Write-Host "Downloading ..."
$o0 = [IO.File]::Create($bin); $part = Join-Path $W 'dl.part'
foreach ($u in $urls.Split(',')) {
  for ($try = 1; $try -le 4; $try++) {
    try {
      $pg = $wc.DownloadString($u); $dl = [regex]::Match($pg, 'class="download" href="([^"]+)"').Groups[1].Value
      if (-not $dl) { throw 'no link' }
      $wc.DownloadFile($dl, $part); break
    } catch { if ($try -eq 4) { throw }; Start-Sleep 5 }
  }
  $b = [IO.File]::ReadAllBytes($part); $o0.Write($b, 0, $b.Length); Write-Host "  got $u"
}
$o0.Close(); Remove-Item $part -ea 0
if ((Get-FileHash $bin -Algorithm SHA256).Hash -ne $hash) { throw 'DOWNLOAD CORRUPT - hash mismatch. Run send again on the old server.' }
Write-Host "Decrypting ..."
$in = [IO.File]::OpenRead($bin); $iv = New-Object byte[] 16; [void]$in.Read($iv, 0, 16)
$aes = [Security.Cryptography.Aes]::Create(); $aes.Key = [Convert]::FromBase64String($k); $aes.IV = $iv
$cs = New-Object Security.Cryptography.CryptoStream($in, $aes.CreateDecryptor(), 'Read')
$o = [IO.File]::Create($zip); $cs.CopyTo($o, 1048576); $o.Close(); $cs.Close()
Write-Host "Extracting ..."
[IO.Compression.ZipFile]::ExtractToDirectory($zip, $tmp)
md $DST -ea 0 | Out-Null
robocopy $tmp $DST /E /XF __manifest.txt /NFL /NDL /NJH /NJS /NP | Out-Null
$missing = @(); $n = 0; $total = 0
foreach ($l in Get-Content (Join-Path $tmp '__manifest.txt')) {
  if ($l -match '^(COUNT|BYTES)\|') { continue }
  $p = $l.Split('|'); $f = Join-Path $DST $p[0]
  if ((Test-Path -LiteralPath $f) -and ((Get-Item -LiteralPath $f -Force).Length -eq [int64]$p[1])) { $n++; $total += [int64]$p[1] } else { $missing += $p[0] }
}
if ($missing.Count -gt 0 -or $n -ne $count -or $total -ne $bytes) {
  Write-Host ("IMPORT PROBLEM: expected {0} files / {1:N0} bytes, found {2} / {3:N0}. Missing or wrong size:" -f $count, $bytes, $n, $total) -ForegroundColor Red
  $missing | % { Write-Host "  $_" }; Write-Host "Nothing was deleted. Send Claude a screenshot." -ForegroundColor Yellow
} else {
  Remove-Item $zip, $bin -ea 0; Remove-Item $tmp -Recurse -Force -ea 0
  Write-Host ("IMPORT OK: {0} files, {1:N0} bytes, all match." -f $n, $total) -ForegroundColor Green
}
