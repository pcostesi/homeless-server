#!/usr/bin/env bash
# flash.sh — build the homeless-server SD card for Raspberry Pi Zero W.
#
# Usage (as root):
#   sudo ./flash.sh /dev/mmcblk0 [--user NAME] [--image URL] [--keys URL]
#
# What it does:
#   1. downloads + sha256-verifies Raspberry Pi OS Lite (armhf, Trixie)
#   2. writes it to <device>          (WIPES THE CARD)
#   3. mounts both partitions and applies overlay/ customizations
#   4. creates the login user, injects GitHub SSH keys, preseeds dnsmasq
#   5. prints the generated password exactly once
set -euo pipefail

REPO_DIR=$(cd "$(dirname "$0")" && pwd)
CACHE="$REPO_DIR/.cache"
WORK=$(mktemp -d /tmp/opencode/flash.XXXXXX)

HOSTNAME=homeless
IMAGE_URL="https://downloads.raspberrypi.com/raspios_lite_armhf/images/raspios_lite_armhf-2026-06-19/2026-06-18-raspios-trixie-armhf-lite.img.xz"
DNSMASQ_VER="2.91-1+deb13u1"
# Raspberry Pi OS armhf targets ARMv6. Debian armhf binaries target ARMv7 and
# crash on a Pi Zero W, so never substitute the Debian pool here.
DEB_POOL="https://mirror.ox.ac.uk/sites/archive.raspbian.org/archive/raspbian/pool/main/d/dnsmasq"
DNSMASQ_ALL_SHA256="89620e344ada8405e904af3bb573ee40edb848761b79e01a9ea1f51fa9134fb8"
DNSMASQ_BASE_SHA256="441c1ca4632129cd98723846ff2d0137dc81681872f6991ff9a7c6249193f6f2"

USER_NAME=""
KEYS_URL=""

log() { echo "==> $*"; }
die() { echo "FATAL: $*" >&2; exit 1; }

cleanup() {
    for m in "$WORK/boot" "$WORK/root"; do
        mountpoint -q "$m" && umount "$m" || true
    done
    rm -rf "$WORK"
}
trap cleanup EXIT

usage() {
    grep '^#' "$0" | sed -n '2,20p'
    exit 1
}

while [ $# -gt 0 ]; do
    case $1 in
        --user) USER_NAME=$2; shift 2 ;;
        --image) IMAGE_URL=$2; shift 2 ;;
        --keys) KEYS_URL=$2; shift 2 ;;
        -h|--help) usage ;;
        *) DEVICE=${1:-}; shift ;;
    esac
done

[ "$(id -u)" -eq 0 ] || die "run with sudo: sudo ./flash.sh <device>"
[ -n "${DEVICE:-}" ] || die "no device given (see --help)"
[ -b "$DEVICE" ] || die "$DEVICE is not a block device"

if [ -z "$USER_NAME" ]; then
    DEFAULT_USER=${SUDO_USER:-}
    if [ -z "$DEFAULT_USER" ] || [ "$DEFAULT_USER" = root ]; then
        DEFAULT_USER=$(logname 2>/dev/null || true)
    fi
    [ "$DEFAULT_USER" = root ] && DEFAULT_USER=""
    read -r -p "Login username [${DEFAULT_USER:-required}]: " ANSWER
    USER_NAME=${ANSWER:-$DEFAULT_USER}
fi
case "$USER_NAME" in
    ""|root|*[!A-Za-z0-9_-]*) die "username must contain only letters, digits, underscores, or hyphens" ;;
esac
KEYS_URL=${KEYS_URL:-"https://github.com/${USER_NAME}.keys"}

SIZE=$(lsblk -bdn -o SIZE "$DEVICE")
if [ "$SIZE" -lt 6000000000 ] || [ "$SIZE" -gt 70000000000 ]; then
    die "$DEVICE is $SIZE bytes — expected an ~8 GB SD card"
fi

echo
lsblk -o NAME,SIZE,VENDOR,MODEL,MOUNTPOINTS "$DEVICE"
echo
echo "About to WIPE $DEVICE ($(( SIZE / 1000000000 )) GB) and install ${HOSTNAME}."
read -r -p "Type the device path again to confirm: " ANSWER
[ "$ANSWER" = "$DEVICE" ] || die "confirmation did not match; aborting"

mkdir -p "$CACHE"
IMG_XZ="$CACHE/$(basename "$IMAGE_URL")"
if [ ! -f "$IMG_XZ" ]; then
    log "downloading $(basename "$IMAGE_URL")"
    curl -fL --retry 3 -o "$IMG_XZ.part" "$IMAGE_URL"
    mv "$IMG_XZ.part" "$IMG_XZ"
fi
log "verifying sha256"
WANT=$(curl -fsSL "${IMAGE_URL}.sha256" | awk '{print $1}')
echo "$WANT  $IMG_XZ" | sha256sum -c - >/dev/null || die "sha256 mismatch for image"

log "writing image to $DEVICE (~20 min at ~7 MB/s)"
xz -T0 -dc "$IMG_XZ" | dd of="$DEVICE" bs=4M conv=fsync status=progress
sync
partprobe "$DEVICE" 2>/dev/null || true
sleep 2

case $DEVICE in
    *[0-9]) P1="${DEVICE}p1"; P2="${DEVICE}p2" ;;
    *) P1="${DEVICE}1"; P2="${DEVICE}2" ;;
esac
mkdir -p "$WORK/boot" "$WORK/root"
mount "$P1" "$WORK/boot"
mount "$P2" "$WORK/root"

### ---- boot partition ------------------------------------------------------
log "boot partition: gadget mode + ssh + user"
grep -q "homeless-server: USB OTG gadget mode" "$WORK/boot/config.txt" || cat >> "$WORK/boot/config.txt" <<'EOF'

# homeless-server: USB OTG gadget mode
dtoverlay=dwc2,dr_mode=peripheral
EOF
CMDLINE=$(tr -d '\n' < "$WORK/boot/cmdline.txt")
CMDLINE=${CMDLINE/modules-load=dwc2,libcomposite/modules-load=dwc2,g_ether}
case " $CMDLINE " in
    *" modules-load=dwc2,g_ether "*) ;;
    *) CMDLINE="$CMDLINE modules-load=dwc2,g_ether" ;;
esac
printf '%s\n' "$CMDLINE" > "$WORK/boot/cmdline.txt"
touch "$WORK/boot/ssh"

PASSWORD=$(openssl rand -base64 18 | tr -dc 'A-Za-z0-9' | cut -c1-16)
HASH=$(openssl passwd -6 "$PASSWORD")
printf '%s:%s\n' "$USER_NAME" "$HASH" > "$WORK/boot/userconf.txt"

### ---- rootfs --------------------------------------------------------------
log "rootfs: hostname, overlay files, keys, dnsmasq"
echo "$HOSTNAME" > "$WORK/root/etc/hostname"
sed -i "s/127\.0\.1\.1.*/127.0.1.1\t$HOSTNAME/" "$WORK/root/etc/hosts"

cp -a "$REPO_DIR/overlay/rootfs/." "$WORK/root/"
chmod 755 "$WORK/root/usr/local/bin/wifi" \
    "$WORK/root/usr/local/bin/provision" \
    "$WORK/root/usr/local/bin/webtools-update"
chmod 600 "$WORK/root/etc/NetworkManager/system-connections/usb0.nmconnection"
chown -R root:root "$WORK/root/usr/local/bin/wifi" \
    "$WORK/root/usr/local/bin/provision" \
    "$WORK/root/usr/local/bin/webtools-update" \
    "$WORK/root/etc/NetworkManager/system-connections/usb0.nmconnection" \
    "$WORK/root/etc/dnsmasq.d/usb0.conf" \
    "$WORK/root/etc/profile.d/homeless-welcome.sh" \
    "$WORK/root/etc/systemd/system/usb0-network.service" \
    "$WORK/root/etc/systemd/system/homer.service" \
    "$WORK/root/etc/systemd/system/it-tools.service" \
    "$WORK/root/etc/nginx/conf.d/cyberchef.conf" \
    "$WORK/root/etc/systemd/system/dnsmasq.service" \
    "$WORK/root/etc/systemd/system/ssh.service" \
    "$WORK/root/etc/sysusers.d/homeless-dnsmasq.conf"

# userconf creates the account at first boot. Pre-creating its home lets us
# install keys, but all parent directories must already belong to the user.
install -d -m 755 -o 1000 -g 1000 "$WORK/root/home/$USER_NAME"
if [ -d "$WORK/root/etc/skel" ]; then
    cp -a "$WORK/root/etc/skel/." "$WORK/root/home/$USER_NAME/"
fi
chown -R 1000:1000 "$WORK/root/home/$USER_NAME"
install -d -m 700 -o 1000 -g 1000 "$WORK/root/home/$USER_NAME/.ssh"
KEYS=$(curl -fsSL --retry 3 "$KEYS_URL") || KEYS=""
if [ -n "$KEYS" ]; then
    printf '%s\n' "$KEYS" > "$WORK/root/home/$USER_NAME/.ssh/authorized_keys"
    chown 1000:1000 "$WORK/root/home/$USER_NAME/.ssh/authorized_keys"
    chmod 600 "$WORK/root/home/$USER_NAME/.ssh/authorized_keys"
else
    echo "WARN: no SSH keys fetched from $KEYS_URL — password login only" >&2
fi

if [ -d "$WORK/root/etc/cloud" ]; then
    : > "$WORK/root/etc/cloud/cloud-init.disabled"
fi

curl --proto '=https' --tlsv1.2 -fsSL -o "$WORK/dnsmasq_all.deb" "$DEB_POOL/dnsmasq_${DNSMASQ_VER}_all.deb"
echo "$DNSMASQ_ALL_SHA256  $WORK/dnsmasq_all.deb" | sha256sum -c - >/dev/null ||
    die "sha256 mismatch for dnsmasq package"
curl --proto '=https' --tlsv1.2 -fsSL -o "$WORK/dnsmasq_base.deb" "$DEB_POOL/dnsmasq-base_${DNSMASQ_VER}_armhf.deb"
echo "$DNSMASQ_BASE_SHA256  $WORK/dnsmasq_base.deb" | sha256sum -c - >/dev/null ||
    die "sha256 mismatch for dnsmasq-base package"
dpkg-deb -x "$WORK/dnsmasq_all.deb" "$WORK/root/"
dpkg-deb -x "$WORK/dnsmasq_base.deb" "$WORK/root/"
readelf -A "$WORK/root/usr/sbin/dnsmasq" | grep -q 'Tag_CPU_arch: v6' ||
    die "Raspbian dnsmasq package is not ARMv6-compatible"
mkdir -p "$WORK/root/etc/systemd/system/multi-user.target.wants"
ln -sf /lib/systemd/system/dnsmasq.service \
    "$WORK/root/etc/systemd/system/multi-user.target.wants/dnsmasq.service"
ln -sf /etc/systemd/system/usb0-network.service \
    "$WORK/root/etc/systemd/system/multi-user.target.wants/usb0-network.service"
# Cable SSH and DHCP do not need a WiFi uplink. Avoid waiting for
# NetworkManager's boot-time online probe before making usb0 usable.
rm -f "$WORK/root/etc/systemd/system/network-online.target.wants/NetworkManager-wait-online.service"

sync
umount "$WORK/boot" "$WORK/root"

cat <<EOF

============================================================
 SD card ready. Remove it, insert into the Pi Zero W,
 use the micro-USB port CLOSEST TO HDMI (data port).

 Login user : $USER_NAME
 Password   : $PASSWORD      <-- shown ONCE, note it now
 SSH keys   : from $KEYS_URL

 First boot takes ~90s. Then plug the cable into a PC:
   ssh $USER_NAME@10.55.0.1     (or $USER_NAME@$HOSTNAME.local)
 On the Pi:  wifi  ->  provision  ->  sudo tailscale up
============================================================
EOF
