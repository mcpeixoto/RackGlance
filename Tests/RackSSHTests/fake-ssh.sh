#!/bin/sh
# Stand-in for /usr/bin/ssh in RackSSH tests. ssh arguments are ignored on purpose.
# Long sleeps use exec so SIGTERM reaches the sleeping process itself and no orphan keeps the pipes open.
cat >/dev/null

case "$FAKE_SSH_MODE" in
stream)
    size=$(wc -c <"$FAKE_SSH_FIXTURE")
    chunk=997   # odd size so chunk edges land mid-line and mid-frame
    i=0
    while [ $((i * chunk)) -lt "$size" ]; do
        dd if="$FAKE_SSH_FIXTURE" bs=$chunk skip=$i count=1 2>/dev/null
        i=$((i + 1))
        sleep 0.01
    done
    exec sleep 100000
    ;;
fail)
    echo "ssh: Could not resolve hostname nowhere.local: nodename nor servname provided, or not known" >&2
    exit 255
    ;;
hang)
    exec sleep 100000
    ;;
*)
    echo "fake-ssh: unknown FAKE_SSH_MODE '$FAKE_SSH_MODE'" >&2
    exit 2
    ;;
esac
