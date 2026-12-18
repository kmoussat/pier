#!/bin/bash
# Updates the official ClamAV signature database into a Docker named volume (pier-clamdb). This is the ONLY step that uses the network,
# it runs in a separate throw-away container; the scanning container never has network access and mounts the volume read-only.
set -euo pipefail
docker volume create pier-clamdb >/dev/null
docker run --rm -v pier-clamdb:/var/lib/clamav --entrypoint sh pier-quarantine:dev -c 'printf "DatabaseMirror database.clamav.net\nDatabaseDirectory /var/lib/clamav\n" > /tmp/freshclam.conf; freshclam --config-file=/tmp/freshclam.conf --stdout --no-warnings' 
