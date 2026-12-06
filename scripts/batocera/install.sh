#!/bin/bash
# Installs (or updates) Forma on a Batocera box, run on the box itself:
#
#   ./install.sh forma-godot-aarch64.tar.gz
#
# Unpacks the build's forma-godot tarball into /userdata/system/forma/godot, installs the `forma`
# user service and its launcher, and enables it: Forma replaces EmulationStation from the next
# boot; `batocera-services start forma` starts it now. The old Tauri Forma, if there is one
# (app/), is removed. Library, settings and saves are not touched. Undo: ./uninstall.sh.
set -eu

tarball="$(readlink -f "${1:?usage: install.sh <forma-godot tarball>}")"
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

rm -rf "$dest/app" "$dest/app.prev" "$dest/app.old"
echo "Installed. Forma replaces EmulationStation from the next boot (./uninstall.sh to undo)."
echo "Now: batocera-services start forma"
