#!/bin/sh
# Guest-side inspection. Input: /in/image (read-only). Output: JSON report on stdout. Never mounts the image.
set -u
W=/work; mkdir -p $W/x
IMG=$W/image
cat > "$IMG"   # the image arrives on stdin: no host folder is ever shared with the guest
SHA=$(sha256sum "$IMG" | cut -d' ' -f1)
SIZE=$(stat -c %s "$IMG")
# Detect filesystem from raw bytes (offsets from the Pier spec notes)
sig() { dd if="$IMG" bs=1 skip=$1 count=$2 2>/dev/null | xxd -p | tr -d '\n'; }
FS=unknown
[ "$(sig 3 8)" = "4e54465320202020" ] && FS=ntfs
[ "$(sig 3 8)" = "4558464154202020" ] && FS=exfat
[ "$(sig 82 5)" = "4641543332" ] && FS=fat32
[ "$(sig 54 5)" = "4641543136" ] && FS=fat16
[ "$(sig 1080 2)" = "53ef" ] && FS=ext
[ "$(sig 0 4)" = "58465342" ] && FS=xfs
[ "$(sig 65600 8)" = "5f42485266535f4d" ] && FS=btrfs
# Extract in user space (7-Zip parses the FS; the guest kernel never sees it)
7z x -y -o"$W/x" "$IMG" >"$W/7z.log" 2>&1; RC=$?
FILES=$(find "$W/x" -type f 2>/dev/null | wc -l)
# Heuristics
AUTORUN=$(find "$W/x" -iname 'autorun.inf' | wc -l)
DOUBLEEXT=$(find "$W/x" -type f \( -iname '*.pdf.exe' -o -iname '*.doc.exe' -o -iname '*.jpg.exe' -o -iname '*.txt.exe' -o -iname '*.pdf.scr' -o -iname '*.docx.js' \) | wc -l)
EXES=$(find "$W/x" -type f | while read -r f; do h=$(head -c 4 "$f" | xxd -p); case "$h" in 4d5a*|7f454c46|cffaedfe|cafebabe) echo "$f";; esac; done | wc -l)
SCRIPTS=$(find "$W/x" -type f \( -iname '*.sh' -o -iname '*.bat' -o -iname '*.cmd' -o -iname '*.ps1' -o -iname '*.vbs' -o -iname '*.js' -o -iname '*.command' \) | wc -l)
ARCH=$(find "$W/x" -type f \( -iname '*.zip' -o -iname '*.7z' -o -iname '*.rar' -o -iname '*.tar*' -o -iname '*.dmg' -o -iname '*.iso' \) | wc -l)
# Malware scan (Pier test signature only in this prototype; production would add the official ClamAV database)
DB="-d /opt/pier/pier-test.ndb"; OFFICIAL=false
if [ -s /var/lib/clamav/main.cvd ] || [ -s /var/lib/clamav/main.cld ]; then DB="-d /var/lib/clamav -d /opt/pier/pier-test.ndb"; OFFICIAL=true; fi
clamscan -r --no-summary $DB "$W/x" >"$W/clam.log" 2>&1
INFECTED=$(grep -c ' FOUND$' "$W/clam.log")
FOUNDLIST=$(grep ' FOUND$' "$W/clam.log" | sed "s#$W/x/##; s/: / => /" | jq -R . | jq -s .)
jq -n --arg sha "$SHA" --argjson size "$SIZE" --arg fs "$FS" --argjson rc "$RC" --argjson files "$FILES" \
  --argjson autorun "$AUTORUN" --argjson dbl "$DOUBLEEXT" --argjson exes "$EXES" --argjson scripts "$SCRIPTS" --argjson arch "$ARCH" \
  --argjson infected "$INFECTED" --argjson found "$FOUNDLIST" --argjson official "$OFFICIAL" \
  '{officialSignatures:$official, sha256:$sha, bytes:$size, filesystem:$fs, extractExit:$rc, files:$files, findings:{autorunInf:$autorun, doubleExtension:$dbl, executables:$exes, scripts:$scripts, archives:$arch, malwareSignatures:$infected}, malware:$found}'
