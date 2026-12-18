#!/bin/sh
# Builds a 32 MB FAT32 test image with a few suspicious-looking but HARMLESS files (no real malware, no EICAR).
set -e
OUT=/tmp/pier-test.img   # written inside the guest; streamed to stdout so no host folder is shared
dd if=/dev/zero of="$OUT" bs=1M count=32 2>/dev/null
mkfs.vfat -F 32 -n PIERTEST "$OUT" >/dev/null
T=$(mktemp -d); cd "$T"
echo "Holiday photos backup" > README.txt
head -c 20000 /dev/urandom > photo.jpg
printf '[autorun]\nopen=setup.exe\nicon=setup.exe,0\n' > autorun.inf
printf 'MZ\220\000fake windows executable header for testing only\n' > invoice.pdf.exe
printf '#!/bin/sh\necho test script\n' > payload.sh
printf 'This file contains the Pier test signature: PIER-TEST-MALWARE-SIGNATURE-0001\n' > pier-test-malware.txt
mkdir docs && echo "meeting notes" > docs/notes.txt
mcopy -i "$OUT" -s README.txt photo.jpg autorun.inf invoice.pdf.exe payload.sh pier-test-malware.txt docs ::/
cat "$OUT"
