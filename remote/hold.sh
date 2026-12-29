#!/usr/bin/env bash
# Keeps the machine until the laptop stops it, the time is up, or nobody has
# been connected for ten minutes. Prints nothing about what is being tested.
lab="$HOME/lab"; end=$(( $(cat "$lab/started") + LAB_MINUTES * 60 )); seen=$(date +%s)
while now=$(date +%s); [ "$now" -lt "$end" ] && [ ! -e "$lab/stop" ]; do
  if [ -s "$lab/open" ]; then
    url=$(cat "$lab/open"); rm -f "$lab/open"
    open -a "$(cat "$lab/browser" 2>/dev/null || echo Safari)" "$url" >/dev/null 2>&1
  fi
  if [ -e "$lab/shoot" ]; then
    rm -f "$lab/shoot"; screencapture -x "$lab/shot.new.png" 2>/dev/null; mv "$lab/shot.new.png" "$lab/shot.png"
  fi
  if lsof -nP -iTCP:2222 -sTCP:ESTABLISHED >/dev/null 2>&1; then seen=$now; fi
  [ $(( now - seen )) -gt 600 ] && break
  sleep 1
done
echo 'Session over'
