#!/bin/sh
# Opens Forma's Godot UI (#322) for a try on a Batocera box, over the current Forma. The current
# Forma reads the gamepads whatever window is in front, so it is paused (frozen, not stopped)
# while the Godot UI is open and resumed when it closes: Back on the systems screen closes it.
# Usage: try-godot.sh [dir [godot options]], dir being the folder forma-godot-aarch64.tar.gz was unpacked in.
dir=${1:-/userdata/forma-godot}
[ $# -gt 0 ] && shift
paused=$(pgrep -x forma; pgrep -f WebKitWebProcess)
resume() { [ -n "$paused" ] && kill -CONT $paused 2>/dev/null; }
trap resume EXIT INT TERM
[ -n "$paused" ] && kill -STOP $paused
cd "$dir" || exit 1
WAYLAND_DISPLAY=${WAYLAND_DISPLAY:-wayland-0} XDG_RUNTIME_DIR=${XDG_RUNTIME_DIR:-/var/run} \
GODOT_SILENCE_ROOT_WARNING=1 FORMA_BESIDE=1 ./forma-godot --display-driver wayland --fullscreen "$@"
