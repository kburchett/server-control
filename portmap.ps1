$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = 3072
md C:\portmap -ea 0 | Out-Null
(New-Object Net.WebClient).DownloadFile('https://the.earth.li/~sgtatham/putty/latest/w64/plink.exe', 'C:\portmap\plink.exe')
Add-Type -A System.Windows.Forms
Write-Host ""
Write-Host "plink downloaded. NOW: on the Portmap page open the key box, press Ctrl+A then Ctrl+C. Waiting up to 6 minutes..." -ForegroundColor Yellow
$k = ''
for ($i = 0; $i -lt 180; $i++) {
  $t = [Windows.Forms.Clipboard]::GetText()
  if ($t -match 'PRIVATE KEY') { $k = $t; break }
  Start-Sleep 2
}
if (-not $k) { throw 'No key was copied within 6 minutes. Run the command again.' }
Set-Content C:\portmap\key.pem $k -Encoding Ascii
Set-Content C:\portmap\run.cmd ':a', 'echo y | C:\portmap\plink.exe -i C:\portmap\key.pem -N -R 63239:localhost:3389 Gyoubu.firsttest@Gyoubu-63239.portmap.host >> C:\portmap\log.txt 2>&1', 'timeout /t 10 /nobreak >nul', 'goto a' -Encoding Ascii
schtasks /delete /tn bore-rdp /f 2>$null | Out-Null
taskkill /f /im bore.exe 2>$null | Out-Null
schtasks /create /tn portmap-rdp /tr C:\portmap\run.cmd /sc onstart /ru SYSTEM /rl HIGHEST /f | Out-Null
schtasks /run /tn portmap-rdp | Out-Null
Write-Host "DONE. Tunnel started: Gyoubu-63239.portmap.host:63239 - tell Claude." -ForegroundColor Green
