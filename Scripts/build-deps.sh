#!/bin/bash
# Builds universal (arm64 + x86_64) third-party pieces from verified source tarballs into ThirdParty/out:
#   libusb (static), ntfs-3g + ntfsfix + libntfs-3g, fuse2fs + e2fsck.  Needs: Xcode CLT, autoconf automake libtool (brew), FUSE-T installed.
# Licences: libusb LGPL-2.1, ntfs-3g GPL-2+/LGPL-2+, e2fsprogs GPL-2 (fuse2fs/e2fsck). Source and the patch we apply are in docs/THIRD_PARTY.md.
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT=$PWD/ThirdParty; OUT=$ROOT/out; DL=$ROOT/dl; mkdir -p "$OUT/lib" "$OUT/include" "$OUT/bin" "$DL"
export PATH=/opt/homebrew/opt/libtool/libexec/gnubin:$PATH
JOBS=$(sysctl -n hw.ncpu)
FUSE_CFLAGS="-I/usr/local/include/fuse -D_FILE_OFFSET_BITS=64 -DFUSE_USE_VERSION=26"
FUSE_LIBS="-L/usr/local/lib -Wl,-rpath,/usr/local/lib -lfuse-t"
fetch() { # url sha file
  [ -f "$DL/$3" ] || curl -sSL -o "$DL/$3" "$1"
  echo "$2  $DL/$3" | shasum -a 256 -c - >/dev/null || { echo "checksum mismatch for $3"; exit 1; }
}
fetch https://github.com/libusb/libusb/releases/download/v1.0.30/libusb-1.0.30.tar.bz2 fea36f34f9156400209595e300840767ab1a385ede1dc7ee893015aea9c6dbaf libusb-1.0.30.tar.bz2
fetch https://github.com/tuxera/ntfs-3g/archive/refs/tags/2026.11.30.tar.gz 3a86ffaac5a10aa7f432de43b30be25777c233ec3108d1b2787ca004f7a467d3 ntfs-3g-2026.11.30.tar.gz
fetch https://downloads.sourceforge.net/project/e2fsprogs/e2fsprogs/v1.47.4/e2fsprogs-1.47.4.tar.gz 2cec05f39c20ee621f14926195664e66e6017190ac8e4bbdb16d86082e43c5da e2fsprogs-1.47.4.tar.gz

for ARCH in arm64 x86_64; do
  B=$ROOT/build/$ARCH; rm -rf "$B"; mkdir -p "$B"
  HOST=""; [ "$ARCH" = x86_64 ] && HOST="--host=x86_64-apple-darwin"
  CCA="clang -arch $ARCH -mmacosx-version-min=14.0"
  echo "== libusb $ARCH"; mkdir -p "$B/libusb" && tar -xjf "$DL/libusb-1.0.30.tar.bz2" -C "$B/libusb" --strip-components=1
  (cd "$B/libusb" && CC="$CCA" ./configure $HOST --disable-shared --enable-static --prefix="$B/prefix" >/dev/null && make -j$JOBS >/dev/null && make install >/dev/null)
  echo "== ntfs-3g $ARCH"; mkdir -p "$B/ntfs" && tar -xzf "$DL/ntfs-3g-2026.11.30.tar.gz" -C "$B/ntfs" --strip-components=1
  (cd "$B/ntfs" && LIBTOOLIZE=glibtoolize ./autogen.sh >/dev/null 2>&1 && CC="$CCA" FUSE_MODULE_CFLAGS="$FUSE_CFLAGS" FUSE_MODULE_LIBS="$FUSE_LIBS" ./configure $HOST --with-fuse=external --disable-ldconfig --disable-static --disable-mount-helper --disable-mtab --prefix="$B/ntfs-prefix" >/dev/null && make -j$JOBS >/dev/null && (make install >/dev/null 2>&1 || true))
  echo "== e2fsprogs $ARCH"; mkdir -p "$B/e2fs" && tar -xzf "$DL/e2fsprogs-1.47.4.tar.gz" -C "$B/e2fs" --strip-components=1
  (cd "$B/e2fs" && patch -s -p0 misc/fuse2fs.c < "$ROOT/../spike/patches/e2fsprogs-1.47.4-fuse2fs-macos.patch" || true
   CC="$CCA" ./configure $HOST --enable-fuse2fs --disable-nls --disable-uuidd --enable-libuuid --enable-libblkid --disable-fsck FUSE_CFLAGS="$FUSE_CFLAGS" FUSE_LIBS="$FUSE_LIBS" >/dev/null && make -j$JOBS >/dev/null)
done
# Combine
lipo -create $ROOT/build/arm64/prefix/lib/libusb-1.0.a $ROOT/build/x86_64/prefix/lib/libusb-1.0.a -output "$OUT/lib/libusb-1.0.a"
cp -R "$ROOT/build/arm64/prefix/include/libusb-1.0" "$OUT/include/"
lipo -create $ROOT/build/arm64/ntfs-prefix/lib/libntfs-3g.92.dylib $ROOT/build/x86_64/ntfs-prefix/lib/libntfs-3g.92.dylib -output "$OUT/lib/libntfs-3g.92.dylib"
mk() { lipo -create "$ROOT/build/arm64/$1" "$ROOT/build/x86_64/$1" -output "$OUT/bin/$2"; }
mk ntfs/src/.libs/ntfs-3g ntfs-3g; mk ntfs/ntfsprogs/.libs/ntfsfix ntfsfix; mk e2fs/misc/fuse2fs fuse2fs; mk e2fs/e2fsck/e2fsck e2fsck; mk ntfs/ntfsprogs/.libs/mkntfs mkntfs; mk e2fs/misc/mke2fs mke2fs
for f in "$OUT"/bin/* "$OUT"/lib/*.dylib; do lipo -info "$f"; done
