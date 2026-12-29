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
# sshd ignores keys that anyone but the system account could have changed.
foreach ($f in 'administrators_authorized_keys', 'ssh_host_ed25519_key') {
  icacls "$data\$f" /inheritance:r /grant '*S-1-5-32-544:F' /grant '*S-1-5-18:F' /remove:g $env:USERNAME | Out-Null
  icacls "$data\$f" /setowner '*S-1-5-18' | Out-Null
}
@"
Port 2222
ListenAddress 127.0.0.1
HostKey __PROGRAMDATA__/ssh/ssh_host_ed25519_key
AuthorizedKeysFile __PROGRAMDATA__/ssh/administrators_authorized_keys
AuthenticationMethods publickey
PasswordAuthentication no
KbdInteractiveAuthentication no
AllowTcpForwarding yes
ClientAliveInterval 10
ClientAliveCountMax 2
"@ | Set-Content "$data\sshd_config"
New-Item -Force HKLM:\SOFTWARE\OpenSSH | Out-Null
Set-ItemProperty HKLM:\SOFTWARE\OpenSSH DefaultShell "$git\bin\bash.exe"
Set-ItemProperty HKLM:\SOFTWARE\OpenSSH DefaultShellCommandOption '-c'
# Both run as scheduled tasks: GitHub ends whatever a step leaves behind, and
# sshd's own service hangs while starting on this image.
function Start-Lasting($name, $exe, $arguments) {
  $do = New-ScheduledTaskAction -Execute $exe -Argument $arguments
  $as = New-ScheduledTaskPrincipal -UserId SYSTEM -RunLevel Highest
  $how = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit ([TimeSpan]::Zero)
  Register-ScheduledTask -TaskName $name -Action $do -Principal $as -Settings $how | Out-Null
  Start-ScheduledTask $name
}
Set-Service sshd -StartupType Disabled
Start-Lasting lab-sshd "$ssh\sshd.exe" "-D -f `"$data\sshd_config`" -E `"$lab\sshd.log`""
foreach ($i in 1..20) { if (Test-NetConnection 127.0.0.1 -Port 2222 -InformationLevel Quiet -WarningAction SilentlyContinue) { break }; Start-Sleep -Milliseconds 300 }
if (-not (Get-NetTCPConnection -LocalPort 2222 -State Listen -ErrorAction SilentlyContinue)) {
  Get-Content "$lab\sshd.log" -ErrorAction SilentlyContinue
  Get-ScheduledTaskInfo lab-sshd | Format-List LastTaskResult
  Get-Process sshd* -ErrorAction SilentlyContinue | Format-Table Id, SessionId, Path
  throw 'sshd is not on its port'
}
Start-Lasting lab-tunnel "$lab\cloudflared.exe" "tunnel --no-autoupdate --logfile `"$lab\tunnel.log`" --url ssh://127.0.0.1:2222"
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

$desk = Start-Process pwsh -PassThru -WindowStyle Hidden -ArgumentList '-NoProfile', '-File', "$PWD\remote\windows-desktop.ps1" -RedirectStandardOutput "$lab\desktop.log"
$p = Start-Process msiexec -Wait -PassThru -ArgumentList '/i', "$lab\vnc.msi", '/quiet', '/norestart', 'ADDLOCAL=Server',
  'SET_USEVNCAUTHENTICATION=1', 'VALUE_OF_USEVNCAUTHENTICATION=0', 'SET_ALLOWLOOPBACK=1', 'VALUE_OF_ALLOWLOOPBACK=1',
  'SET_LOOPBACKONLY=1', 'VALUE_OF_LOOPBACKONLY=1', 'SET_ACCEPTHTTPCONNECTIONS=1', 'VALUE_OF_ACCEPTHTTPCONNECTIONS=0'
"TightVNC installer: $($p.ExitCode)"
$desk | Wait-Process -Timeout 45 -ErrorAction SilentlyContinue
Get-Content "$lab\desktop.log"
foreach ($i in 1..40) { if (Get-NetTCPConnection -LocalPort 5900 -State Listen -ErrorAction SilentlyContinue) { break }; Start-Sleep -Milliseconds 500 }
'{"kind":"vnc","port":5900}' | Set-Content "$lab\screen.json"
"Desktop session $((Get-Process -Id $PID).SessionId), interactive $([Environment]::UserInteractive)"
'Door open'
exit 0
