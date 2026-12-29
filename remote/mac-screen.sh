#!/usr/bin/env bash
set -euxo pipefail
lab="$HOME/lab"
if [ "$LAB_DEVICE" = mac ]; then
  # Screen sharing password: random, readable only through the SSH door.
  pw=$(LC_ALL=C tr -dc 'a-z0-9' < /dev/urandom | head -c 8 || true)
  (umask 077; printf '%s' "$pw" > "$lab/vncpw")
  kick=/System/Library/CoreServices/RemoteManagement/ARDAgent.app/Contents/Resources/kickstart
  set +x
  sudo "$kick" -activate -configure -access -on -users "$USER" -privs -all -restart -agent -console \
    -clientopts -setvnclegacy -vnclegacy yes -setvncpw -vncpw "$pw" || true
  set -x
  for _ in $(seq 60); do nc -z 127.0.0.1 5900 && break; sleep 0.5; done
  echo '{"kind":"vnc","port":5900}' > "$lab/screen.json"
else
  want='iPhone 18 Pro'; [ "$LAB_DEVICE" = ipad ] && want='iPad Pro 11-inch (M5)'
  udid=$(xcrun simctl list devices available -j | python3 -c '
import json, sys
want = sys.argv[1]
found = [([int(n) for n in rt.rsplit("iOS-", 1)[1].split("-")], d["udid"])
         for rt, ds in json.load(sys.stdin)["devices"].items() if "iOS-" in rt
         for d in ds if d["name"] == want]
print(max(found)[1])' "$want")
  echo "$udid" > "$lab/udid"
  npm install --silent --prefix "$lab" serve-sim@0.1.51 &
  xcrun simctl boot "$udid"
  xcrun simctl bootstatus "$udid"
  wait
  nohup "$lab/node_modules/.bin/serve-sim" -p 3200 --fit --panes none "$udid" > "$lab/serve.log" 2>&1 &
  for _ in $(seq 120); do curl -fs -o /dev/null http://127.0.0.1:3200/ && break; sleep 0.5; done
  echo '{"kind":"web","port":3200}' > "$lab/screen.json"
fi
