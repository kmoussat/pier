#!/bin/bash
# Spike: build a hand-assembled FSKit extension with Command Line Tools only. Usage: ./build.sh [adhoc|dev]
set -euo pipefail
cd "$(dirname "$0")"; MODE=${1:-adhoc}
OUT=out; rm -rf $OUT; APP=$OUT/PierHello.app; EXT=$APP/Contents/PlugIns/PierHelloFS.appex
mkdir -p $APP/Contents/MacOS $EXT/Contents/MacOS
swiftc -O -parse-as-library -application-extension -target arm64-apple-macos26.0 Ext.swift -o $OUT/ext-arm64 -framework FSKit -framework ExtensionFoundation
swiftc -O -parse-as-library -application-extension -target x86_64-apple-macos26.0 Ext.swift -o $OUT/ext-x86 -framework FSKit -framework ExtensionFoundation || echo "x86_64 slice failed"
if [ -f $OUT/ext-x86 ]; then lipo -create $OUT/ext-arm64 $OUT/ext-x86 -output $EXT/Contents/MacOS/PierHelloFS; else cp $OUT/ext-arm64 $EXT/Contents/MacOS/PierHelloFS; fi
swiftc -O App.swift -o $APP/Contents/MacOS/PierHello
cp ext-Info.plist $EXT/Contents/Info.plist; cp app-Info.plist $APP/Contents/Info.plist
if [ "$MODE" = dev ]; then ID=$(security find-identity -v -p codesigning | awk '/Apple Development/{print $2; exit}'); else ID=-; fi
codesign --force --sign "$ID" --entitlements ext.entitlements --options runtime $EXT
codesign --force --sign "$ID" $APP
codesign -dv --entitlements - $EXT 2>&1 | grep -E "Identifier|Signature|fskit|sandbox" || true
