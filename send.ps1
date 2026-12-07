& {
$ErrorActionPreference = 'Stop'
Add-Type -A System.IO.Compression.FileSystem
if (-not $k -or -not $t) { throw 'Use the full command Claude gave you (it sets $k and $t).' }
if (-not $DLSRC) { $DLSRC = Join-Path $env:USERPROFILE 'Downloads' }
if (-not $DLWORK) { $DLWORK = 'C:\' }
[Net.ServicePointManager]::SecurityProtocol = 3072
[Net.ServicePointManager]::Expect100Continue = $false
function Why($e) { $x = $e.Exception; while ($x.InnerException) { $x = $x.InnerException }; $m = $x.Message; if ($x.Response) { $m += ' [HTTP ' + [int]$x.Response.StatusCode + ']' }; $m }
function Up($relay, [byte[]]$buf, $name) {
  $req = $null
  if ($relay -eq 'tmpfiles') {
    $bd = '----' + [guid]::NewGuid().ToString('N')
    $head = [Text.Encoding]::ASCII.GetBytes("--$bd`r`nContent-Disposition: form-data; name=`"file`"; filename=`"$name`"`r`nContent-Type: application/octet-stream`r`n`r`n")
    $tail = [Text.Encoding]::ASCII.GetBytes("`r`n--$bd--`r`n")
    $req = [Net.HttpWebRequest]::Create('https://tmpfiles.org/api/v1/upload'); $req.ContentType = "multipart/form-data; boundary=$bd"
  } else {
    $head = [byte[]]@(); $tail = [byte[]]@()
    $req = [Net.HttpWebRequest]::Create("https://filebin.net/$t/$name"); $req.ContentType = 'application/octet-stream'
  }
  $req.Method = 'POST'; $req.UserAgent = 'Mozilla/5.0'; $req.AllowWriteStreamBuffering = $false
  $req.ContentLength = $head.Length + $buf.Length + $tail.Length; $req.Timeout = 1800000; $req.ReadWriteTimeout = 600000
  $rs = $req.GetRequestStream(); if ($head.Length) { $rs.Write($head, 0, $head.Length) }; $rs.Write($buf, 0, $buf.Length); if ($tail.Length) { $rs.Write($tail, 0, $tail.Length) }; $rs.Close()
  $resp = (New-Object IO.StreamReader($req.GetResponse().GetResponseStream())).ReadToEnd()
  if ($relay -eq 'tmpfiles') { ($resp | ConvertFrom-Json).data.url -replace '^http://', 'https://' -replace 'tmpfiles\.org/', 'tmpfiles.org/dl/' } else { "https://filebin.net/$t/$name" }
}
# --- pick a relay + piece size that works from THIS server ---
$relay = $null; $CH = 0
foreach ($c in @(@('tmpfiles',50MB),@('filebin',50MB),@('tmpfiles',10MB),@('filebin',10MB),@('tmpfiles',2MB),@('filebin',2MB))) {
  if (($DLONLY -and $c[0] -ne $DLONLY) -or ($DLMAX -and $c[1] -gt $DLMAX)) { continue }
  $probe = New-Object byte[] $c[1]; (New-Object Random).NextBytes($probe)
  try { [void](Up $c[0] $probe 'probe.bin'); $relay = $c[0]; $CH = $c[1]; Write-Host ("Relay test OK: {0}, {1} MB pieces" -f $c[0], ($c[1]/1MB)); break }
  catch { Write-Host ("Relay test failed: {0} {1} MB: {2}" -f $c[0], ($c[1]/1MB), (Why $_)) -ForegroundColor Yellow }
}
if (-not $relay) { Write-Host 'No relay accepts uploads from this server. Send Claude this screen.' -ForegroundColor Red; return }
$zip = Join-Path $DLWORK 'dl.zip'
Remove-Item $zip, (Join-Path $DLWORK 'dl.bin'), 'C:\downloads-export.zip', 'C:\downloads-manifest.txt' -ea 0
Write-Host "Reading $DLSRC ..."
$files = @(Get-ChildItem $DLSRC -Recurse -File -Force)
$bytes = ($files | Measure-Object Length -Sum).Sum
$free = (New-Object IO.DriveInfo((Split-Path $DLWORK -Qualifier))).AvailableFreeSpace
Write-Host ("Found {0} files, {1:N0} bytes. Free disk: {2:N0} bytes." -f $files.Count, $bytes, $free)
if ($free -lt $bytes + 100MB) { Write-Host 'NOT ENOUGH DISK SPACE to make the archive. Free some space and run again.' -ForegroundColor Red; return }
Write-Host "Zipping..."
[IO.Compression.ZipFile]::CreateFromDirectory($DLSRC, $zip, 'Optimal', $false)
$za = [IO.Compression.ZipFile]::Open($zip, 'Update')
$mw = New-Object IO.StreamWriter($za.CreateEntry('__manifest.txt').Open())
foreach ($f in $files) { $mw.WriteLine($f.FullName.Substring($DLSRC.Length + 1) + '|' + $f.Length) }
$mw.WriteLine("COUNT|$($files.Count)"); $mw.WriteLine("BYTES|$bytes"); $mw.Close(); $za.Dispose()
$aes = [Security.Cryptography.Aes]::Create(); $aes.Key = [Convert]::FromBase64String($k)
$sha = [Security.Cryptography.SHA256]::Create()
$fs = [IO.File]::OpenRead($zip); $urls = @(); $part = 0
Write-Host ("Uploading {0:N0} MB in pieces via {1}..." -f ($fs.Length/1MB), $relay)
while ($fs.Position -lt $fs.Length) {
  $plain = New-Object byte[] ([Math]::Min($CH, $fs.Length - $fs.Position)); $got = 0
  while ($got -lt $plain.Length) { $got += $fs.Read($plain, $got, $plain.Length - $got) }
  [void]$sha.TransformBlock($plain, 0, $plain.Length, $null, 0)
  $aes.GenerateIV(); $buf = $aes.IV + $aes.CreateEncryptor().TransformFinalBlock($plain, 0, $plain.Length)
  $part++; $ok = $false
  for ($try = 1; $try -le 4 -and -not $ok; $try++) {
    try { $urls += (Up $relay $buf "p$part.bin"); $ok = $true }
    catch { Write-Host "  piece $part try $try failed: $(Why $_)" -ForegroundColor Yellow; Start-Sleep 5 }
  }
  if (-not $ok) { throw "Could not upload piece $part." }
  Write-Host ("  piece {0} done ({1:N0} / {2:N0} MB)" -f $part, ($fs.Position/1MB), ($fs.Length/1MB))
}
$fs.Close(); [void]$sha.TransformFinalBlock((New-Object byte[] 0), 0, 0)
$hash = ($sha.Hash | % { $_.ToString('X2') }) -join ''
(New-Object Net.WebClient).UploadString("https://ntfy.sh/$t", "$hash|$($files.Count)|$bytes|" + ($urls -join ',')) | Out-Null
Remove-Item $zip -ea 0
Write-Host ("SENT OK: {0} files, {1:N0} bytes. The new server picks it up by itself." -f $files.Count, $bytes) -ForegroundColor Green
}


