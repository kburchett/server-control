$ErrorActionPreference = 'Stop'
Add-Type -A System.IO.Compression.FileSystem
$dst = Join-Path $env:USERPROFILE 'Downloads'
$share = '\\tsclient\C\old-server-downloads'
$zip = 'C:\downloads-export.zip'; $man = 'C:\downloads-manifest.txt'; $tmp = 'C:\dl-import'
if (-not (Test-Path "$share\downloads-export.zip")) { throw "Can't find $share. Tick Drives in this session (Edit session > Advanced RDP settings), reconnect, run again." }
Remove-Item $zip, $man -ea 0; Remove-Item $tmp -Recurse -Force -ea 0
Write-Host "Copying from your PC ..."
Copy-Item "$share\downloads-export.zip" $zip -Force; Copy-Item "$share\downloads-manifest.txt" $man -Force
$m = Get-Content $man
$wantHash = ($m | ? { $_ -like 'SHA256|*' }).Split('|')[1]
if ((Get-FileHash $zip -Algorithm SHA256).Hash -ne $wantHash) { throw 'ZIP CORRUPT - hash does not match. Run the export again.' }
Write-Host "Extracting ..."
[IO.Compression.ZipFile]::ExtractToDirectory($zip, $tmp)
md $dst -ea 0 | Out-Null
robocopy $tmp $dst /E /NFL /NDL /NJH /NJS /NP | Out-Null
$missing = @(); $n = 0; $total = 0
foreach ($l in $m) {
  if ($l -match '^(COUNT|BYTES|SHA256)\|') { continue }
  $p = $l.Split('|'); $rel = $p[0]; $len = [int64]$p[1]
  $f = Join-Path $dst $rel
  if ((Test-Path $f) -and ((Get-Item $f -Force).Length -eq $len)) { $n++; $total += $len } else { $missing += $rel }
}
$wantCount = [int](($m | ? { $_ -like 'COUNT|*' }).Split('|')[1]); $wantBytes = [int64](($m | ? { $_ -like 'BYTES|*' }).Split('|')[1])
if ($missing.Count -gt 0 -or $n -ne $wantCount -or $total -ne $wantBytes) {
  Write-Host ("IMPORT PROBLEM: expected {0} files / {1:N0} bytes, found {2} / {3:N0}. Missing or wrong size:" -f $wantCount, $wantBytes, $n, $total) -ForegroundColor Red
  $missing | ForEach-Object { Write-Host "  $_" }
  Write-Host "Nothing was deleted. Send Claude a screenshot." -ForegroundColor Yellow
} else {
  Remove-Item $share -Recurse -Force; Remove-Item $zip, $man -ea 0; Remove-Item $tmp -Recurse -Force -ea 0
  Write-Host ("IMPORT OK: {0} files, {1:N0} bytes, all match. Temporary copy on your PC removed." -f $n, $total) -ForegroundColor Green
}
