#!/bin/bash
# Pier quarantine prototype: inspect an untrusted disk image inside a locked-down Linux guest. Usage: Scripts/quarantine-scan.sh IMAGE
# The guest has no network, a read-only root, no capabilities, and receives the image on stdin (no shared folders).
# The image is never mounted on the host or in the guest: 7-Zip parses the filesystem in user space.
set -euo pipefail
IMG=$1
[ -f "$IMG" ] || { echo "no such image: $1" >&2; exit 2; }
docker image inspect pier-quarantine:dev >/dev/null 2>&1 || docker build -q -t pier-quarantine:dev "$(dirname "$0")/../Quarantine" >/dev/null
VOL=(); docker volume inspect pier-clamdb >/dev/null 2>&1 && VOL=(-v pier-clamdb:/var/lib/clamav:ro)
docker run --rm -i --network none ${VOL[@]+"${VOL[@]}"} --read-only --tmpfs /work:rw,size=1g,mode=1777 --tmpfs /tmp:rw,size=64m \
  --cap-drop ALL --security-opt no-new-privileges --pids-limit 256 --memory 3g --cpus 2 \
  pier-quarantine:dev scan.sh < "$IMG"
