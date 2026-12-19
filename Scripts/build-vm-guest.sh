#!/bin/bash
# Builds the embedded mini-VM guest (arm64): kernel Image + initramfs (Alpine initramfs + 7-Zip, ClamAV, jq + Pier scripts).
# Output: ThirdParty/vm/{Image,initramfs,clamdb.img}. Needs: curl, python3, bsdtar, Docker (only at build time, to fetch Alpine packages).
# TODO before release: verify the Alpine files against a pinned SHA-256 / apk signatures (they are fetched over HTTPS only).
set -euo pipefail
cd "$(dirname "$0")/.."
OUT=ThirdParty/vm; mkdir -p $OUT/dl $OUT/apk $OUT/add
B=https://dl-cdn.alpinelinux.org/alpine/latest-stable/releases/aarch64/netboot
for f in vmlinuz-virt initramfs-virt; do [ -s $OUT/dl/$f ] || curl -fsS -o $OUT/dl/$f $B/$f; done
python3 -I - <<PY
import struct,gzip
d=open("$OUT/dl/vmlinuz-virt","rb").read()
off,size=struct.unpack_from("<II",d,8)   # EFI zboot: gzip payload offset and size
open("$OUT/Image","wb").write(gzip.decompress(d[off:off+size]))
PY
DOCKER=${DOCKER:-/Applications/Docker.app/Contents/Resources/bin/docker}
[ -s $OUT/apk/apks.tar ] || $DOCKER run --rm alpine:3.22 sh -c 'mkdir -p /o; apk update >/dev/null 2>&1; apk fetch -R -o /o clamav jq 7zip >/dev/null 2>&1; tar -C /o -cf - .' > $OUT/apk/apks.tar
mkdir -p $OUT/apk/x && bsdtar -xf $OUT/apk/apks.tar -C $OUT/apk/x
for f in $OUT/apk/x/*.apk; do case "$f" in *musl-1*|*busybox*|*ssl_client*) continue;; esac; tar -xzf "$f" -C $OUT/add 2>/dev/null || true; done
mkdir -p $OUT/add/opt/pier; cp Quarantine/pier-test.ndb Quarantine/vm/scan.sh Quarantine/vm/extract.sh $OUT/add/opt/pier/; cp Quarantine/vm/init $OUT/add/init
(cd $OUT/add && bsdtar --format newc --uid 0 --gid 0 -cf - . | gzip -9 > ../add.cpio.gz)
cat $OUT/dl/initramfs-virt $OUT/add.cpio.gz > $OUT/initramfs
# Signature database as a FAT image (read-only second disk): the initramfs kernel modules include vfat but not ext4. Built from the pier-clamdb Docker volume.
if [ ! -s $OUT/clamdb.img ] && $DOCKER volume inspect pier-clamdb >/dev/null 2>&1; then
  $DOCKER run --rm -v pier-clamdb:/db alpine sh -c 'apk add -q dosfstools mtools >/dev/null 2>&1; truncate -s 256M /i.img; mkfs.vfat -n PIERDB /i.img >/dev/null; for f in /db/*.cvd /db/*.cld; do [ -f "$f" ] && mcopy -i /i.img "$f" ::/; done; cat /i.img' > $OUT/clamdb.img
fi
ls -la $OUT/Image $OUT/initramfs $OUT/clamdb.img 2>&1 | awk '{print $5, $9}'
