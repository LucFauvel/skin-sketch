#!/bin/sh
# The iPhone USB service needs root; everything else runs as the host user so files stay theirs.
set -e
# xtool takes the home folder from the user database, not from $HOME.
echo "dev:x:$HOST_UID:$HOST_GID::/state:/bin/sh" >> /etc/passwd
if [ -d /dev/bus/usb ]; then
  usbmuxd --foreground >/dev/null 2>&1 & # its own daemon mode never returns in a container
  sleep 1
fi
exec setpriv --reuid="$HOST_UID" --regid="$HOST_GID" --clear-groups "$@"
