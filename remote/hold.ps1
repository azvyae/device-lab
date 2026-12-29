# Keeps the machine until the laptop stops it, the time is up, or nobody has
# been connected for ten minutes. Prints nothing about what is being tested.
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
$lab = "$HOME\lab"
$end = [int64](Get-Content "$lab\started") + [int]$env:LAB_MINUTES * 60
"Tunnel processes: $(@(Get-Process cloudflared -ErrorAction SilentlyContinue).Count), sshd: $(@(Get-Process sshd -ErrorAction SilentlyContinue).Count)"
$seen = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
while ($true) {
  $now = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
  if ($now -ge $end -or (Test-Path "$lab\stop")) { break }
  if (Test-Path "$lab\open") {
    $url = (Get-Content "$lab\open" -Raw).Trim(); Remove-Item "$lab\open"
    if (-not $tidied) {
      # First login leaves the Start menu open and a WSL installer waiting.
      Get-Process StartMenuExperienceHost, wsl, WindowsTerminal -ErrorAction SilentlyContinue | Stop-Process -Force
      $tidied = $true
    }
    $b = if (Test-Path "$lab\browser") { (Get-Content "$lab\browser" -Raw).Trim() } else { 'msedge' }
    try { Start-Process $b '--start-maximized', $url | Out-Null } catch { 'Could not open the browser' }
  }
  if (Test-Path "$lab\shoot") {
    Remove-Item "$lab\shoot"
    $r = [System.Windows.Forms.SystemInformation]::VirtualScreen
    $image = [System.Drawing.Bitmap]::new($r.Width, $r.Height)
    $pen = [System.Drawing.Graphics]::FromImage($image)
    $pen.CopyFromScreen($r.Location, [System.Drawing.Point]::Empty, $r.Size)
    $image.Save("$lab\shot.new.png"); $pen.Dispose(); $image.Dispose()
    Move-Item -Force "$lab\shot.new.png" "$lab\shot.png"
  }
  if (Get-NetTCPConnection -LocalPort 2222 -State Established -ErrorAction SilentlyContinue) { $seen = $now }
  if ($now - $seen -gt 600) { break }
  Start-Sleep 1
}
'Session over'
exit 0
