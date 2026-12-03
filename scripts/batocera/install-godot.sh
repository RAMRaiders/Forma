#!/bin/bash
# Makes Forma's Godot UI (#341) the box's Forma, run on the box itself:
#
#   ./install-godot.sh forma-godot-aarch64.tar.gz [--remove-tauri]
#
# Unpacks the develop build's forma-godot tarball into /userdata/system/forma/godot and installs
# the service and launcher as install.sh does: forma-standalone starts the Godot UI whenever it
# is there. --remove-tauri also deletes the Tauri Forma (app/, app.prev/). Library, settings and
# saves are not touched. Undo: remove /userdata/system/forma/godot (the Tauri app, if kept,
# starts again), or ./uninstall.sh for EmulationStation.
set -eu

tarball="$(readlink -f "${1:?usage: install-godot.sh <forma-godot tarball> [--remove-tauri]}")"
remove_tauri="${2:-}"
here="$(cd "$(dirname "$0")" && pwd)"
dest=/userdata/system/forma

mkdir -p "$dest/bin" /userdata/system/services
work="$(mktemp -d "$dest/.install.XXXXXX")"
trap 'rm -rf "$work"' EXIT

tar xzf "$tarball" -C "$work"
[ -x "$work/forma-godot" ] && [ -f "$work/forma-godot.pck" ] || { echo "not a forma-godot tarball" >&2; exit 1; }

install -m 755 "$here/forma-service" /userdata/system/services/forma
if /userdata/system/services/forma status | grep -q "is running"; then
    echo "Stopping the running Forma…"
    /userdata/system/services/forma stop
    sleep 2
fi

rm -rf "$dest/godot.old"
[ -d "$dest/godot" ] && mv "$dest/godot" "$dest/godot.old"
mv "$work" "$dest/godot"
chmod 755 "$dest/godot"
trap - EXIT
rm -rf "$dest/godot.old"

install -m 755 "$here/forma-standalone" "$dest/bin/forma-standalone"
batocera-services enable forma
batocera-settings-set system.es.atstartup 0

if [ "$remove_tauri" = --remove-tauri ]; then
    rm -rf "$dest/app" "$dest/app.prev" "$dest/app.old"
    echo "The Tauri Forma is removed."
fi
echo "Installed: Forma starts its Godot UI. Now: batocera-services start forma"
