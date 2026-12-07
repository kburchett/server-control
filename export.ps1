$ErrorActionPreference = 'Stop'
Add-Type -A System.IO.Compression.FileSystem
$src = Join-Path $env:USERPROFILE 'Downloads'
$zip = 'C:\downloads-export.zip'; $man = 'C:\downloads-manifest.txt'
$dst = '\\tsclient\C\old-server-downloads'
if (-not (Test-Path '\\tsclient\C')) { throw 'Your PC drive is not shared into this session. Tick Drives (Edit session > Advanced RDP settings), reconnect, run this again.' }
Remove-Item $zip, $man -ea 0
Write-Host "Reading $src ..."
$files = Get-ChildItem $src -Recurse -File -Force
$lines = $files | ForEach-Object { $_.FullName.Substring($src.Length + 1) + '|' + $_.Length }
$bytes = ($files | Measure-Object Length -Sum).Sum
Write-Host ("Found {0} files, {1:N0} bytes. Zipping (can take a few minutes)..." -f $files.Count, $bytes)
[IO.Compression.ZipFile]::CreateFromDirectory($src, $zip, 'Optimal', $false)
$hash = (Get-FileHash $zip -Algorithm SHA256).Hash
$lines + ('COUNT|' + $files.Count) + ('BYTES|' + $bytes) + ('SHA256|' + $hash) | Set-Content $man -Encoding UTF8
Write-Host "Copying to your PC (one file)..."
md $dst -ea 0 | Out-Null
Copy-Item $zip $dst -Force; Copy-Item $man $dst -Force
$h2 = (Get-FileHash (Join-Path $dst 'downloads-export.zip') -Algorithm SHA256).Hash
if ($h2 -ne $hash) { throw 'COPY MISMATCH - the file on your PC differs. Run this again.' }
Remove-Item $zip, $man -ea 0
Write-Host ("EXPORT OK: {0} files, {1:N0} bytes. Now run the import line on the NEW server." -f $files.Count, $bytes) -ForegroundColor Green
