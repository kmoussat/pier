#!/bin/sh
# Guest-side copy-out: extracts the requested files from the raw disk in user space (7-Zip) and prints them framed as
#   FILE <size> <base64 of the relative path>
#   <base64 of the content>
#   END
# The host unpacks these itself (sanitising names, refusing anything but regular files). Nothing is mounted, nothing is executed.
IMG=$1; LIST=$2; W=/work/out; mkdir -p $W
7z x -y -spd -o"$W" "$IMG" -i@"$LIST" >/work/7z-out.log 2>&1
FOUND=0; while IFS= read -r p; do [ -f "$W/$p" ] && FOUND=$((FOUND+1)); done < "$LIST"
if [ "$FOUND" -eq 0 ]; then   # names did not match the archive layout: extract everything and pick from it (same layout as the scan)
  7z x -y -o"$W" "$IMG" >/work/7z-out.log 2>&1
fi
while IFS= read -r p; do
  f="$W/$p"
  if [ -f "$f" ] && [ ! -L "$f" ]; then
    echo "FILE $(stat -c %s "$f") $(printf '%s' "$p" | base64 | tr -d '\n')"
    base64 "$f"
    echo "END"
  fi
done < "$LIST"
