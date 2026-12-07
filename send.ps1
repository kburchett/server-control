& {
$ErrorActionPreference = 'Stop'
if (-not $k -or -not $t) { throw 'Use the full command Claude gave you (it sets $k and $t).' }
if (-not $DLSRC) { $DLSRC = Join-Path $env:USERPROFILE 'Downloads' }
[Net.ServicePointManager]::SecurityProtocol = 3072
[Net.ServicePointManager]::Expect100Continue = $false
function Why($e) { $x = $e.Exception; while ($x.InnerException) { $x = $x.InnerException }; $m = $x.Message; if ($x.Response) { $m += ' [HTTP ' + [int]$x.Response.StatusCode + ']' }; $m }
function Up($relay, [byte[]]$buf, $name) {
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
  if ($relay -eq 'tmpfiles') { [regex]::Match($resp, 'tmpfiles\.org/([^/]+)/').Groups[1].Value } else { 'x' }
}
function Enc([byte[]]$plain) { $aes.GenerateIV(); $aes.IV + $aes.CreateEncryptor().TransformFinalBlock($plain, 0, $plain.Length) }
$aes = [Security.Cryptography.Aes]::Create(); $aes.Key = [Convert]::FromBase64String($k)
# --- pick a relay + piece size that works from THIS server ---
$relay = $null; $CH = 0
foreach ($c in @(@('tmpfiles',50MB),@('tmpfiles',10MB),@('filebin',10MB),@('tmpfiles',2MB),@('filebin',2MB))) {
  if (($DLONLY -and $c[0] -ne $DLONLY) -or ($DLMAX -and $c[1] -gt $DLMAX)) { continue }
  $probe = New-Object byte[] $c[1]; (New-Object Random).NextBytes($probe)
  try { [void](Up $c[0] $probe 'probe.bin'); $relay = $c[0]; $CH = $c[1]; Write-Host ("Relay test OK: {0}, {1} MB pieces" -f $c[0], ($c[1]/1MB)); break }
  catch { Write-Host ("Relay test failed: {0} {1} MB: {2}" -f $c[0], ($c[1]/1MB), (Why $_)) -ForegroundColor Yellow }
}
if (-not $relay) { Write-Host 'No relay accepts uploads from this server. Send Claude this screen.' -ForegroundColor Red; return }
Remove-Item 'C:\dl.zip', 'C:\dl.bin', 'C:\downloads-export.zip', 'C:\downloads-manifest.txt' -ea 0
Write-Host "Reading $DLSRC ..."
$files = @(Get-ChildItem $DLSRC -Recurse -File -Force | Sort-Object FullName)
$bytes = ($files | Measure-Object Length -Sum).Sum
Write-Host ("Found {0} files, {1:N0} bytes. Nothing is zipped or copied to disk." -f $files.Count, $bytes)
$lines = @($files | % { $_.FullName.Substring($DLSRC.Length + 1) + '|' + $_.Length }) + "COUNT|$($files.Count)" + "BYTES|$bytes"
$ids = @(Up $relay (Enc ([Text.Encoding]::UTF8.GetBytes(($lines -join "`n")))) 'p0.bin')
$data = @($files | ? { $_.Length -gt 0 }); $fi = 0; $cur = $null; $left = 0; $remaining = $bytes
$sha = [Security.Cryptography.SHA256]::Create(); $part = 0; $sent = 0
while ($remaining -gt 0) {
  $n = [int][Math]::Min($CH, $remaining); $plain = New-Object byte[] $n; $pos = 0
  while ($pos -lt $n) {
    if (-not $cur) { $cur = New-Object IO.FileStream($data[$fi].FullName, 'Open', 'Read', 'ReadWrite'); $left = $data[$fi].Length }
    $r = $cur.Read($plain, $pos, [int][Math]::Min($left, $n - $pos))
    if ($r -le 0) { throw "File changed while reading: $($data[$fi].FullName)" }
    $pos += $r; $left -= $r
    if ($left -eq 0) { $cur.Close(); $cur = $null; $fi++ }
  }
  [void]$sha.TransformBlock($plain, 0, $n, $null, 0); $remaining -= $n; $part++
  $buf = Enc $plain; $ok = $false
  for ($try = 1; $try -le 4 -and -not $ok; $try++) {
    try { $ids += (Up $relay $buf "p$part.bin"); $ok = $true }
    catch { Write-Host "  piece $part try $try failed: $(Why $_)" -ForegroundColor Yellow; Start-Sleep 5 }
  }
  if (-not $ok) { throw "Could not upload piece $part." }
  $sent += $n; Write-Host ("  piece {0} done ({1:N0} / {2:N0} MB)" -f $part, ($sent/1MB), ($bytes/1MB))
}
[void]$sha.TransformFinalBlock((New-Object byte[] 0), 0, 0)
$hash = ($sha.Hash | % { $_.ToString('X2') }) -join ''
(New-Object Net.WebClient).UploadString("https://ntfy.sh/$t", "$hash|$($files.Count)|$bytes|$relay|" + ($ids -join ',')) | Out-Null
Write-Host ("SENT OK: {0} files, {1:N0} bytes. The new server picks it up by itself." -f $files.Count, $bytes) -ForegroundColor Green
}
