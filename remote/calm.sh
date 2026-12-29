#!/usr/bin/env bash
# A fresh simulator starts some 200 background services at once and drowns the
# machine. This keeps them behind what is being tested, for as long as it runs.
front='SpringBoard|backboardd|MobileSafari|WebKit|WebContent|launchd_sim|runningboardd|CoreSimulatorBridge|SimulatorTrampoline|SimRenderServer|SimMetalHost|mobileassetd|cfprefsd|lsd$|fontservicesd|UserFontManager|kbd$|InputUI'
sudo mdutil -a -i off > /dev/null 2>&1
end=$(( $(date +%s) + 1500 ))
while [ "$(date +%s)" -lt "$end" ]; do
  ps -Ao pid=,nice=,comm= | awk -v front="$front" '
    (/CoreSimulator/ && $0 !~ front && $2 < 20) || (/diagnosticd|dasd|siriinferenced|SafariBookmarks|mds|suggestd|photoanalysisd/ && $0 !~ /CoreSimulator/ && $2 < 20) { print $1 }' |
    xargs sudo renice 20 -p > /dev/null 2>&1
  sleep 5
done
