# Runs on GitHub's Windows 11. Opens a key-only SSH door for the laptop, then
# shares the desktop through TightVNC, reachable only through that door.
$ErrorActionPreference = 'Stop'
$lab = "$HOME\lab"; $out = "$PWD\lab-out"
New-Item -ItemType Directory -Force $lab, $out | Out-Null
[DateTimeOffset]::UtcNow.ToUnixTimeSeconds() | Set-Content "$lab\started"
$git = 'C:\Program Files\Git'
curl.exe -fsSL --retry 3 -o "$lab\cloudflared.exe" https://github.com/cloudflare/cloudflared/releases/latest/download/cloudflared-windows-amd64.exe
curl.exe -fsSL --retry 3 -o "$lab\vnc.msi" https://www.tightvnc.com/download/2.8.85/tightvnc-2.8.85-gpl-setup-64bit.msi

# Git's own sshd runs as this user, inside this desktop session.
$u = & "$git\usr\bin\cygpath.exe" -u $lab
& "$git\usr\bin\ssh-keygen.exe" -q -t ed25519 -N '' -f "$u/host"
Copy-Item authorized_keys "$lab\authorized_keys"
@"
Port 2222
ListenAddress 127.0.0.1
HostKey $u/host
PidFile $u/sshd.pid
AuthorizedKeysFile $u/authorized_keys
AuthenticationMethods publickey
PasswordAuthentication no
KbdInteractiveAuthentication no
StrictModes no
AllowTcpForwarding yes
ClientAliveInterval 15
"@.Replace("`r", '') | Set-Content -NoNewline "$lab\sshd_config"
Add-Content "$lab\sshd_config" "`n" -NoNewline
Start-Process -WindowStyle Hidden "$git\usr\bin\sshd.exe" -ArgumentList '-D', '-f', "$u/sshd_config", '-E', "$u/sshd.log"
Start-Process -WindowStyle Hidden "$lab\cloudflared.exe" -ArgumentList 'tunnel', '--no-autoupdate', '--url', 'ssh://127.0.0.1:2222' -RedirectStandardError "$lab\tunnel.log"
$name = $null
foreach ($i in 1..60) {
  $name = Select-String -Path "$lab\tunnel.log" -Pattern '[a-z0-9-]+\.trycloudflare\.com' -AllMatches -ErrorAction SilentlyContinue |
    ForEach-Object { $_.Matches.Value } | Where-Object { $_ -notlike 'api.*' } | Select-Object -First 1
  if ($name) { break }
  Start-Sleep -Milliseconds 500
}
if (-not $name) { Get-Content "$lab\tunnel.log" -Tail 20; throw 'No tunnel' }
$key = ((Get-Content "$lab\host.pub") -split ' ')[0..1] -join ' '
@{ host = $name; user = $env:USERNAME; hostKey = $key } | ConvertTo-Json -Compress | Set-Content "$out\door.json"

$p = Start-Process msiexec -Wait -PassThru -ArgumentList '/i', "$lab\vnc.msi", '/quiet', '/norestart', 'ADDLOCAL=Server',
  'SET_USEVNCAUTHENTICATION=1', 'VALUE_OF_USEVNCAUTHENTICATION=0', 'SET_ALLOWLOOPBACK=1', 'VALUE_OF_ALLOWLOOPBACK=1',
  'SET_LOOPBACKONLY=1', 'VALUE_OF_LOOPBACKONLY=1', 'SET_ACCEPTHTTPCONNECTIONS=1', 'VALUE_OF_ACCEPTHTTPCONNECTIONS=0'
"TightVNC installer: $($p.ExitCode)"
foreach ($i in 1..40) { if (Get-NetTCPConnection -LocalPort 5900 -State Listen -ErrorAction SilentlyContinue) { break }; Start-Sleep -Milliseconds 500 }
'{"kind":"vnc","port":5900}' | Set-Content "$lab\screen.json"
"Desktop session $((Get-Process -Id $PID).SessionId), interactive $([Environment]::UserInteractive)"
'Door open'
