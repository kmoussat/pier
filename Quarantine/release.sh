#!/bin/bash
# Release selected files from an inspected image to a host folder, one-way: the guest extracts them (7-Zip, no mount) and streams a tar
# to stdout; the host unpacks it and tags every file with the macOS quarantine flag so Gatekeeper treats it as downloaded from the internet.
# Usage: Quarantine/release.sh IMAGE DESTDIR [path-in-image ...]   (no paths = everything that is not flagged by the scan)
set -euo pipefail
IMG=$1; DEST=$2; shift 2; mkdir -p "$DEST"
docker run --rm -i --network none --read-only --tmpfs /work:rw,size=1g,mode=1777 --tmpfs /tmp:rw,size=64m --cap-drop ALL --security-opt no-new-privileges --pids-limit 256 --memory 3g \
  pier-quarantine:dev release-guest.sh "$@" < "$IMG" | tar -x -C "$DEST" -f -
find "$DEST" -type f -exec xattr -w com.apple.quarantine "0083;$(printf '%x' "$(date +%s)");Pier;" {} \;
echo "released into $DEST (quarantine flag set)"
