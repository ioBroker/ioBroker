#!/usr/bin/env bash
# Checks that the adapters web and devices, which the installer adds on a first installation,
# have an instance and that it runs. A failed "iobroker add" does not stop the installer, so
# without this check nobody would notice.
# Run it when the admin is reachable, i.e. when the controller has started.
set -u

LIST=""
for _ in $(seq 1 30); do
    LIST=$(iobroker list instances 2>&1)
    MISSING=""
    for ADAPTER in web devices; do
        # "+" marks an instance that is alive
        if ! grep -qE "^\+ +system\.adapter\.$ADAPTER\.0 " <<<"$LIST"; then
            MISSING="$MISSING $ADAPTER"
        fi
    done
    if [ -z "$MISSING" ]; then
        echo "web.0 and devices.0 are running"
        exit 0
    fi
    sleep 5
done

echo "These adapters have no running instance:$MISSING"
echo "$LIST"
exit 1
