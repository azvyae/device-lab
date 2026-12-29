#!/usr/bin/env bash
# Runs on GitHub's Mac. Opens a key-only SSH door for the laptop, then starts
# the simulator stream (ios, ipad) or screen sharing (mac).
set -euo pipefail
lab="$HOME/lab"; out="$PWD/lab-out"
cpu=arm64; [ "$(uname -m)" = x86_64 ] && cpu=amd64
mkdir -p "$lab" "$out"; chmod 700 "$lab"
date +%s > "$lab/started"

# --- the door -------------------------------------------------------------
curl -fsSL --retry 3 https://github.com/cloudflare/cloudflared/releases/latest/download/cloudflared-darwin-$cpu.tgz | tar xz -C "$lab"
ssh-keygen -q -t ed25519 -N '' -f "$lab/host"
install -m 600 authorized_keys "$lab/authorized_keys"
cat > "$lab/sshd_config" <<CONF
Port 2222
ListenAddress 127.0.0.1
HostKey $lab/host
PidFile $lab/sshd.pid
AuthorizedKeysFile $lab/authorized_keys
AuthenticationMethods publickey
PasswordAuthentication no
KbdInteractiveAuthentication no
UsePAM no
StrictModes no
AllowTcpForwarding yes
ClientAliveInterval 10
ClientAliveCountMax 2
SetEnv PATH=/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin
CONF
# First in line for the processor, or a booting simulator starves the door.
sudo nice -n -20 sudo -u "$USER" /usr/sbin/sshd -f "$lab/sshd_config" -E "$lab/sshd.log"
host=''
for try in 1 2 3 4 5; do
  : > "$lab/tunnel.log"
  nohup sudo nice -n -20 sudo -u "$USER" "$lab/cloudflared" tunnel --no-autoupdate --protocol http2 --url ssh://127.0.0.1:2222 > "$lab/tunnel.log" 2>&1 &
  # Now and then Cloudflare takes long to answer, or doesn't at all.
  for _ in $(seq 90); do
    host=$(grep -oE '[a-z0-9]+(-[a-z0-9]+){2,}\.trycloudflare\.com' "$lab/tunnel.log" | head -1 || true)
    [ -n "$host" ] && break 2; sleep 0.5
  done
  echo "No tunnel name on try $try"; grep -iE 'err|fail|quick' "$lab/tunnel.log" | tail -5 || true
  sudo pkill -x cloudflared || true; sleep $(( try * 3 ))
done
[ -n "$host" ] || exit 1
printf '{"host":"%s","user":"%s","hostKey":"%s"}\n' "$host" "$USER" "$(cut -d' ' -f1,2 "$lab/host.pub")" > "$out/door.json"

# --- the screen, finished in the background while the laptop connects -----
nohup bash remote/mac-screen.sh > "$lab/screen.log" 2>&1 &
echo 'Door open'
