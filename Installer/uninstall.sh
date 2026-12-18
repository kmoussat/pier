#!/bin/bash
# Removes Pier. Usage: /Applications/Pier.app/Contents/Resources/uninstall.sh [--purge]   (--purge also deletes settings)
set -u
APP=/Applications/Pier.app
echo "Stopping Pier and unregistering the helper..."
pkill -x Pier 2>/dev/null
[ -x "$APP/Contents/MacOS/Pier" ] && "$APP/Contents/MacOS/Pier" --unregister-helper 2>/dev/null
unmount_all() { for m in /Volumes/Pier-*; do [ -d "$m" ] && /sbin/umount "$m" 2>/dev/null; done; }
unmount_all
echo "Removing $APP (administrator password may be requested)..."
sudo rm -rf "$APP"
sudo pkgutil --forget io.github.kmoussat.pier >/dev/null 2>&1
[ "${1:-}" = "--purge" ] && defaults delete io.github.kmoussat.pier 2>/dev/null && echo "Settings removed."
echo "Done. Also remove 'pier-helper' from System Settings > General > Login Items & Extensions if it is still listed."
