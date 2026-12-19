#!/bin/bash
# UI test (needs Accessibility for the terminal): selection, drag phone->Finder, drag Finder->phone. Uses screen points; adjust if the layout changes.
set -u
ADB=~/Library/Android/sdk/platform-tools/adb; HERE=$(cd "$(dirname "$0")" && pwd); S=/private/tmp/claude-503/s/599057368118/scratchpad; D=$S/dropdest
rm -rf $D; mkdir -p $D; echo "pier drag test $(date +%s)" > $S/pier-drag-test.txt; echo "from the mac $(date +%s)" > $D/from-mac.txt
$ADB push $S/pier-drag-test.txt /sdcard/Download/pier-drag-test.txt >/dev/null
pkill -f "Pier.app/Contents/MacOS/Pier"; sleep 1; open "$HERE/../../dist/Pier.app" --args --select-android; sleep 13
read -r PID _ PB <<< "$(screenprobe windows 2>&1 | grep -E '^[0-9]+\sPier\sPier' | head -1 | tr '\t' ' ')"
BOUNDS=$(screenprobe windows 2>&1 | grep -E '^[0-9]+\sPier\sPier' | head -1 | grep -o '\[[0-9,-]* ' | tr -d '[ '); OX=${BOUNDS%,*}; OY=${BOUNDS#*,}
mclick --smooth $((OX+620)) $((OY+133)) >/dev/null; sleep 3        # Download chip
mclick --smooth $((OX+770)) $((OY+163)) >/dev/null; sleep 1        # filter field
osascript -e 'tell application "System Events" to keystroke "pier-drag-test"'; sleep 2
ROW_X=$((OX+340)); ROW_Y=$((OY+230))
echo "== select"; mclick --smooth $ROW_X $ROW_Y >/dev/null; sleep 1; screencapture -x -o -l $PID $S/ui-sel.png
open $D; sleep 3; osascript -e 'tell application "Finder" to set bounds of window "dropdest" to {1180, 140, 1700, 460}' >/dev/null 2>&1
osascript -e 'tell application "Finder" to activate' >/dev/null; sleep 1; mclick --smooth $((OX+380)) $((OY+25)) >/dev/null; sleep 1
echo "== drag phone -> Finder"; "$HERE/pier-drag" $ROW_X $ROW_Y 1560 400; sleep 8; ls $D
echo "== drag Finder -> phone"; FX=$(screenprobe ax Finder 2>&1 | grep 'from-mac.txt' | head -1 | grep -o 'c=[0-9]*,[0-9]*' | head -1 | tr -d 'c='); "$HERE/pier-drag" ${FX%,*} ${FX#*,} $((OX+300)) $((OY+330)); sleep 8
$ADB shell 'ls /sdcard/Download | grep -E "from-mac|pier-drag"'
$ADB shell 'rm -f /sdcard/Download/pier-drag-test.txt /sdcard/Download/from-mac.txt'
osascript -e 'tell application "Finder" to close window "dropdest"' >/dev/null 2>&1; rm -rf $D
