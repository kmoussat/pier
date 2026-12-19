#!/bin/sh
# Guest-side inspection of the raw disk /dev/vda (read-only block device). Prints one JSON object. Never mounts the disk: 7-Zip parses it in user space.
IMG=$1; W=/work; mkdir -p $W/x
SIZE=$(( $(cat /sys/block/vda/size) * 512 ))
SHA=$(sha256sum "$IMG" | cut -d' ' -f1)
hex() { dd if="$IMG" bs=1 skip=$1 count=$2 2>/dev/null | od -An -tx1 -v | tr -d ' \n'; }
FS=unknown
[ "$(hex 3 8)" = "4e54465320202020" ] && FS=ntfs
[ "$(hex 3 8)" = "4558464154202020" ] && FS=exfat
[ "$(hex 82 5)" = "4641543332" ] && FS=fat32
[ "$(hex 54 5)" = "4641543136" ] && FS=fat16
[ "$(hex 1080 2)" = "53ef" ] && FS=ext
[ "$(hex 0 4)" = "58465342" ] && FS=xfs
[ "$(hex 65600 8)" = "5f42485266535f4d" ] && FS=btrfs
7z x -y -o"$W/x" "$IMG" >"$W/7z.log" 2>&1; RC=$?
FILES=$(find "$W/x" -type f 2>/dev/null | wc -l)
AUTORUN=$(find "$W/x" -iname 'autorun.inf' | wc -l)
DOUBLEEXT=$(find "$W/x" -type f \( -iname '*.pdf.exe' -o -iname '*.doc.exe' -o -iname '*.jpg.exe' -o -iname '*.txt.exe' -o -iname '*.pdf.scr' -o -iname '*.docx.js' \) | wc -l)
EXES=$(find "$W/x" -type f | while read -r f; do h=$(head -c 4 "$f" | od -An -tx1 | tr -d ' \n'); case "$h" in 4d5a*|7f454c46|cffaedfe|cafebabe) echo "$f";; esac; done | wc -l)
SCRIPTS=$(find "$W/x" -type f \( -iname '*.sh' -o -iname '*.bat' -o -iname '*.cmd' -o -iname '*.ps1' -o -iname '*.vbs' -o -iname '*.js' -o -iname '*.command' \) | wc -l)
ARCH=$(find "$W/x" -type f \( -iname '*.zip' -o -iname '*.7z' -o -iname '*.rar' -o -iname '*.tar*' -o -iname '*.dmg' -o -iname '*.iso' \) | wc -l)
DB="-d /opt/pier/pier-test.ndb"; OFFICIAL=false
if [ -s /db/main.cvd ] || [ -s /db/main.cld ]; then DB="-d /db -d /opt/pier/pier-test.ndb"; OFFICIAL=true; fi
clamscan -r --no-summary $DB "$W/x" >"$W/clam.log" 2>&1
echo "PIER-VM-DEBUG: clamscan: $(head -c 300 $W/clam.log | tr "\n" "|")"
# File listing for the explorer in the app (relative paths, sizes); capped at 5000 entries
find "$W/x" -type f -exec stat -c '%s	%n' {} + 2>/dev/null | head -n 5000 | sed "s#	$W/x/#	#" | jq -R -s -M -c 'split("\n")[:-1] | map(split("\t")) | map({p: .[1], s: (.[0] | tonumber)})' > $W/entries.json 2>/dev/null
[ -s $W/entries.json ] || echo '[]' > $W/entries.json
TRUNC=false; [ "$FILES" -gt 5000 ] && TRUNC=true
INFECTED=$(grep -c ' FOUND$' "$W/clam.log")
FOUNDLIST=$(grep ' FOUND$' "$W/clam.log" | sed "s#$W/x/##; s/: / => /" | jq -M -R . | jq -M -s .)
[ -n "$FOUNDLIST" ] || FOUNDLIST='[]'
jq -nMc --arg sha "$SHA" --argjson size "$SIZE" --arg fs "$FS" --argjson rc "$RC" --argjson files "$FILES" \
  --argjson autorun "$AUTORUN" --argjson dbl "$DOUBLEEXT" --argjson exes "$EXES" --argjson scripts "$SCRIPTS" --argjson arch "$ARCH" \
  --slurpfile entries $W/entries.json --argjson trunc "$TRUNC" --argjson infected "$INFECTED" --argjson found "$FOUNDLIST" --argjson official "$OFFICIAL" \
  '{officialSignatures:$official, sha256:$sha, bytes:$size, filesystem:$fs, extractExit:$rc, files:$files, findings:{autorunInf:$autorun, doubleExtension:$dbl, executables:$exes, scripts:$scripts, archives:$arch, malwareSignatures:$infected}, malware:$found, entries:$entries[0], truncated:$trunc}'
