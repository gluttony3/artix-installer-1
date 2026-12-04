#!/bin/sh
# profile-sync-daemon wrapper for dinit:
#  - startup: mount tmpfs overlays for browser profiles
#  - hourly resync: flush tmpfs changes back to disk
#  - unsync on TERM/INT: clean stop when the session ends
/usr/bin/profile-sync-daemon startup || exit 1
trap '/usr/bin/profile-sync-daemon unsync; exit 0' TERM INT
while :; do
	sleep 3600 &
	wait "$!" || exit 0
	/usr/bin/profile-sync-daemon resync || true
done
