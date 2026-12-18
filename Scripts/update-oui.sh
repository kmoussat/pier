#!/bin/bash
# Regenerates Sources/PierCore/Resources/oui.tsv from the IEEE MA-L registry (public data). Usage: Scripts/update-oui.sh
set -euo pipefail
cd "$(dirname "$0")/.."
curl -sSL -m 120 -o /tmp/pier-oui.csv https://standards-oui.ieee.org/oui/oui.csv
python3 -I - <<'PY'
import csv
rows = list(csv.reader(open('/tmp/pier-oui.csv', encoding='utf-8', errors='replace')))[1:]
out = sorted({(r[1].strip().upper(), r[2].strip().replace('\t', ' ')) for r in rows if len(r) > 2 and len(r[1].strip()) == 6})
open('Sources/PierCore/Resources/oui.tsv', 'w').write(''.join(f'{a}\t{n}\n' for a, n in out))
print(len(out), 'prefixes')
PY
