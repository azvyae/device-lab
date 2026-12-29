#!/usr/bin/env bash
# Lets Apple's own screen sharing see the screen and send clicks. Only for
# GitHub's throwaway Macs, which come with system protection switched off.
set -euo pipefail
for service in kTCCServiceScreenCapture kTCCServicePostEvent kTCCServiceAccessibility; do
  sudo sqlite3 "/Library/Application Support/com.apple.TCC/TCC.db" \
    "insert or replace into access (service, client, client_type, auth_value, auth_reason, auth_version, indirect_object_identifier, flags)
     values ('$service', 'com.apple.screensharing.agent', 0, 2, 4, 1, 'UNUSED', 0);"
done
sudo killall tccd 2>/dev/null || true
