#!/bin/bash
# Give a repeatable experiment its own namespace names and per-client resolver files.
set -euo pipefail
[[ $EUID == 0 ]] || { echo "Run with sudo"; exit 1; }
if [[ ${OFFICE_SANDBOX:-} != yes ]]; then
  exec unshare --mount --net --propagation private env OFFICE_SANDBOX=yes bash "$0" "$@"
fi
mkdir -p /run/netns /etc/netns
mount -t tmpfs tmpfs /run/netns
mount -t tmpfs tmpfs /etc/netns
exec "$@"
