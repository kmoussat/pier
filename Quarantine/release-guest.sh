#!/bin/sh
# Guest side of release.sh: extract with 7-Zip, drop anything ClamAV flags or that looks like autorun, tar the rest to stdout.
set -u
W=/work; mkdir -p $W/x $W/out; cat > $W/image
7z x -y -o"$W/x" $W/image >/dev/null 2>&1
DB="-d /opt/pier/pier-test.ndb"; [ -s /var/lib/clamav/main.cvd ] || [ -s /var/lib/clamav/main.cld ] && DB="-d /var/lib/clamav -d /opt/pier/pier-test.ndb"
clamscan -r --no-summary $DB "$W/x" 2>/dev/null | sed -n 's/: .* FOUND$//p' > $W/flagged
if [ $# -gt 0 ]; then for p in "$@"; do [ -e "$W/x/$p" ] && cp -R "$W/x/$p" "$W/out/"; done; else cp -R "$W/x/." "$W/out/"; fi
while read -r f; do rm -rf "$W/out/${f#$W/x/}"; done < $W/flagged
find "$W/out" -iname autorun.inf -delete
tar -c -C "$W/out" .
