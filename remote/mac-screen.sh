#!/usr/bin/env bash
# Puts something to look at behind the door: the Mac's desktop, or a simulator.
set -euo pipefail
lab="$HOME/lab"

share_desktop() {
  # Screen sharing asks for the account's password. It is only readable
  # through the SSH door, and never printed.
  (umask 077; sudo python3 remote/login.py > "$lab/vncpw")
  bash remote/allow-screen.sh
  sudo /System/Library/CoreServices/RemoteManagement/ARDAgent.app/Contents/Resources/kickstart \
    -activate -configure -access -on -users "$USER" -privs -all -restart -agent -console
  for _ in $(seq 60); do nc -z 127.0.0.1 5900 && break; sleep 0.5; done
}
ready() { printf '%s\n' "$1" > "$lab/screen.new"; mv "$lab/screen.new" "$lab/screen.json"; echo "Ready after $(( $(date +%s) - $(cat "$lab/started") )) s"; }

if [ "$LAB_DEVICE" = mac ]; then
  share_desktop
  ready '{"kind":"vnc","port":5900}'
  exit
fi

want='iPhone 17 Pro'; [ "$LAB_DEVICE" = ipad ] && want='iPad Pro 11-inch (M5)'
udid=$(xcrun simctl list devices available -j | python3 -c '
import json, sys
want = sys.argv[1]
found = [([int(n) for n in rt.rsplit("iOS-", 1)[1].split("-")], d["udid"])
         for rt, ds in json.load(sys.stdin)["devices"].items() if "iOS-" in rt
         for d in ds if d["name"] == want]
print(max(found)[1])' "$want")
echo "$udid" > "$lab/udid"
nohup bash remote/calm.sh > /dev/null 2>&1 &

if [ "$(uname -m)" = x86_64 ]; then
  # serve-sim needs an Arm Mac. Here Apple's Simulator app is shown instead.
  share_desktop
  open -a Simulator --args -CurrentDeviceUDID "$udid"
  xcrun simctl bootstatus "$udid" -b
  ready '{"kind":"vnc","port":5900}'
else
  npm install --silent --prefix "$lab" serve-sim@0.1.51
  xcrun simctl bootstatus "$udid" -b
  nohup "$lab/node_modules/.bin/serve-sim" -p 3200 --fit --panes none "$udid" > "$lab/serve.log" 2>&1 &
  for _ in $(seq 120); do curl -fs -o /dev/null http://127.0.0.1:3200/ && break; sleep 0.5; done
  # The page answers long before the first picture does.
  for _ in $(seq 60); do
    perl -e 'alarm 20; exec @ARGV' "$lab/node_modules/.bin/serve-sim" screenshot "$lab/first.jpg" -d "$udid" > /dev/null 2>&1 && break
    sleep 2
  done
  ready '{"kind":"web","port":3200}'
fi
