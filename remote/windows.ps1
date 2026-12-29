# Runs on GitHub's Windows 11. Opens a key-only SSH door for the laptop, then
# shares the desktop through TightVNC, reachable only through that door.
$ErrorActionPreference = 'Stop'
$lab = "$HOME\lab"; $out = "$PWD\lab-out"
New-Item -ItemType Directory -Force $lab, $out | Out-Null
[DateTimeOffset]::UtcNow.ToUnixTimeSeconds() | Set-Content "$lab\started"
$git = 'C:\Program Files\Git'
curl.exe -fsSL --retry 3 -o "$lab\cloudflared.exe" https://github.com/cloudflare/cloudflared/releases/latest/download/cloudflared-windows-amd64.exe
curl.exe -fsSL --retry 3 -o "$lab\ssh.msi" https://github.com/PowerShell/Win32-OpenSSH/releases/download/10.4.0.0p1-Preview/OpenSSH-ARM64-v10.4.0.0.msi
curl.exe -fsSL --retry 3 -o "$lab\vnc.msi" https://www.tightvnc.com/download/2.8.85/tightvnc-2.8.85-gpl-setup-64bit.msi

# Microsoft's OpenSSH as a service, with Git's bash as the shell.
$p = Start-Process msiexec -Wait -PassThru -ArgumentList '/i', "$lab\ssh.msi", '/quiet', '/norestart', 'ADDLOCAL=Server'
"OpenSSH installer: $($p.ExitCode)"
$ssh = "$env:ProgramFiles\OpenSSH"
Stop-Service sshd -ErrorAction SilentlyContinue
$data = "$env:ProgramData\ssh"
New-Item -ItemType Directory -Force $data | Out-Null
Remove-Item "$data\ssh_host_*" -ErrorAction SilentlyContinue
& "$ssh\ssh-keygen.exe" -q -t ed25519 -N '' -f "$data\ssh_host_ed25519_key"
if (-not (Test-Path "$data\ssh_host_ed25519_key.pub")) { throw 'No host key' }
Copy-Item authorized_keys "$data\administrators_authorized_keys"
icacls "$data\administrators_authorized_keys" /inheritance:r /grant '*S-1-5-32-544:F' /grant '*S-1-5-18:F' | Out-Null
icacls "$data\ssh_host_ed25519_key" /inheritance:r /grant '*S-1-5-32-544:F' /grant '*S-1-5-18:F' | Out-Null
@"
Port 2222
ListenAddress 127.0.0.1
HostKey __PROGRAMDATA__/ssh/ssh_host_ed25519_key
AuthorizedKeysFile __PROGRAMDATA__/ssh/administrators_authorized_keys
AuthenticationMethods publickey
PasswordAuthentication no
KbdInteractiveAuthentication no
AllowTcpForwarding yes
ClientAliveInterval 15
"@ | Set-Content "$data\sshd_config"
New-Item -Force HKLM:\SOFTWARE\OpenSSH | Out-Null
Set-ItemProperty HKLM:\SOFTWARE\OpenSSH DefaultShell "$git\bin\bash.exe"
Set-ItemProperty HKLM:\SOFTWARE\OpenSSH DefaultShellCommandOption '-c'
& "$ssh\sshd.exe" -t
if ($LASTEXITCODE) { throw 'sshd does not accept its settings' }
try { Start-Service sshd } catch {
  Get-WinEvent -LogName 'OpenSSH/Operational', 'OpenSSH/Admin' -MaxEvents 10 -ErrorAction SilentlyContinue | ForEach-Object Message
  Get-CimInstance Win32_Service -Filter "Name='sshd'" | Format-List PathName, StartName, ExitCode, State
  icacls $data; icacls "$data\ssh_host_ed25519_key"
  & "$ssh\sshd.exe" -T | Select-Object -First 8
  throw
}
foreach ($i in 1..20) { if (Test-NetConnection 127.0.0.1 -Port 2222 -InformationLevel Quiet -WarningAction SilentlyContinue) { break }; Start-Sleep -Milliseconds 300 }
$listen = Get-NetTCPConnection -State Listen -OwningProcess (Get-Process sshd | ForEach-Object Id) -ErrorAction SilentlyContinue
"sshd listens on: $(($listen | ForEach-Object { "$($_.LocalAddress):$($_.LocalPort)" }) -join ', ')"
if ($listen.LocalPort -notcontains 2222) {
  Get-WinEvent -LogName 'OpenSSH/Operational' -MaxEvents 10 -ErrorAction SilentlyContinue | ForEach-Object Message
  throw 'sshd is not on its port'
}
# A scheduled task, because GitHub ends whatever a step leaves behind.
$do = New-ScheduledTaskAction -Execute "$lab\cloudflared.exe" -Argument "tunnel --no-autoupdate --logfile `"$lab\tunnel.log`" --url ssh://127.0.0.1:2222"
$as = New-ScheduledTaskPrincipal -UserId SYSTEM -RunLevel Highest
$how = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit ([TimeSpan]::Zero)
Register-ScheduledTask -TaskName lab-tunnel -Action $do -Principal $as -Settings $how | Out-Null
Start-ScheduledTask lab-tunnel
$name = $null
foreach ($i in 1..60) {
  Start-Sleep -Milliseconds 500
  if (-not (Test-Path "$lab\tunnel.log")) { continue }
  $name = Select-String -Path "$lab\tunnel.log" -Pattern '[a-z0-9]+(-[a-z0-9]+){2,}\.trycloudflare\.com' -AllMatches -ErrorAction SilentlyContinue |
    ForEach-Object { $_.Matches.Value } | Select-Object -First 1
  if ($name) { break }
}
if (-not $name) { Get-Content "$lab\tunnel.log" -Tail 20; throw 'No tunnel' }
$key = ((Get-Content "$data\ssh_host_ed25519_key.pub") -split ' ')[0..1] -join ' '
@{ host = $name; user = $env:USERNAME; hostKey = $key } | ConvertTo-Json -Compress | Set-Content "$out\door.json"

$p = Start-Process msiexec -Wait -PassThru -ArgumentList '/i', "$lab\vnc.msi", '/quiet', '/norestart', 'ADDLOCAL=Server',
  'SET_USEVNCAUTHENTICATION=1', 'VALUE_OF_USEVNCAUTHENTICATION=0', 'SET_ALLOWLOOPBACK=1', 'VALUE_OF_ALLOWLOOPBACK=1',
  'SET_LOOPBACKONLY=1', 'VALUE_OF_LOOPBACKONLY=1', 'SET_ACCEPTHTTPCONNECTIONS=1', 'VALUE_OF_ACCEPTHTTPCONNECTIONS=0'
"TightVNC installer: $($p.ExitCode)"
foreach ($i in 1..40) { if (Get-NetTCPConnection -LocalPort 5900 -State Listen -ErrorAction SilentlyContinue) { break }; Start-Sleep -Milliseconds 500 }
'{"kind":"vnc","port":5900}' | Set-Content "$lab\screen.json"
"Desktop session $((Get-Process -Id $PID).SessionId), interactive $([Environment]::UserInteractive)"
'Door open'
exit 0
