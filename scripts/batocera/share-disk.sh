#!/bin/sh
# share-disk.sh <uuid> <TARGET:/subdir>... : mounts folders of an external share disk over the
# card's /userdata, as Batocera's `sharedevice_partN=TARGET@uuid:/subdir` lines do, without the
# long wait when the disk is not plugged in.
#
# Batocera tries each `sharedevice_partN` line on its own, 15 times 4 s by default: with three
# lines and no disk that is three minutes of black screen before the box boots from its card.
# A USB disk shows up as a USB storage device within seconds of power-on, long before its
# partitions can be read (a hard disk spinning up takes ~20 s). So: no USB storage device after
# SEEN seconds → no disk, boot from the card now. One there → wait up to WAIT for the partition.
#
# Called by Batocera's S11share from /boot/batocera-boot.conf, in place of the part lines:
#   sharedevice=DEVICES
#   sharedevice_cmd1=sh /boot/forma/share-disk.sh <uuid> ROMS:/roms BIOS:/bios SAVES:/saves
# It always succeeds: without the disk, what Batocera mounted from the card stays, and Forma
# uses the box's own library (forma-standalone's choose_library).

UUID=$1
shift
SEEN=${FORMA_SHARE_SEEN:-6}
WAIT=${FORMA_SHARE_WAIT:-60}
LOG=/var/log/forma-share.log

log() { echo "$(date '+%H:%M:%S') $*" >> "$LOG"; }

usb_storage() {
    for d in /sys/bus/usb/drivers/usb-storage/*:* /sys/bus/usb/drivers/uas/*:*; do
        [ -e "$d" ] && return 0
    done
    return 1
}

t=0
while ! usb_storage; do
    if [ "$t" -ge "$SEEN" ]; then
        log "no USB disk after ${SEEN}s: booting from the card"
        exit 0
    fi
    sleep 1
    t=$((t + 1))
done

t=0
while ! dev=$(blkid -U "$UUID" 2> /dev/null) || [ -z "$dev" ]; do
    if [ "$t" -ge "$WAIT" ]; then
        log "a USB disk, but not $UUID after ${WAIT}s: booting from the card"
        exit 0
    fi
    sleep 1
    t=$((t + 1))
done

fstype=$(blkid -s TYPE -o value "$dev")
[ "$fstype" = ntfs ] && fstype=ntfs-3g
disk=/var/forma-share
mkdir -p "$disk"
if ! mount -t "$fstype" "$dev" "$disk"; then
    log "$dev ($UUID) did not mount: booting from the card"
    exit 0
fi

for pair in "$@"; do
    target=${pair%%:*}
    sub=${pair#*:}
    case "$target" in
        SHARE) dir=/userdata ;;
        ROMS) dir=/userdata/roms ;;
        BIOS) dir=/userdata/bios ;;
        SAVES) dir=/userdata/saves ;;
        MUSIC) dir=/userdata/music ;;
        SCREENSHOTS) dir=/userdata/screenshots ;;
        *) log "unknown target $target: skipped"; continue ;;
    esac
    mkdir -p "$dir" "$disk$sub"
    if mount --bind "$disk$sub" "$dir"; then
        log "$target: $dev$sub on $dir"
    else
        log "$target: $dev$sub did not mount on $dir"
    fi
done
exit 0
