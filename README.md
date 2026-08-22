# homeless-server

A headless pocket server on a **Raspberry Pi Zero W**: plug it into your computer or
iPhone with one cable and SSH in — no monitor, no keyboard, no other network needed.

```
 iPhone / PC ──usb-cable── [Pi Zero W | usb0 = 10.55.0.1] ──wifi── Internet
   gets 10.55.0.x              SSH here                    (hotspot/home)
                               Tailscale = reach it anywhere
```

## What you get

- Raspberry Pi OS Lite (Trixie, armhf) — apt-based, minimal, headless
- USB gadget mode: the Pi appears as a wired Ethernet adapter, serving DHCP
  at `10.55.0.1`
- SSH enabled; the flasher prompts for a username (defaulting to the invoking
  user), fetches that GitHub user's public keys, and generates a password
- `wifi` — interactive network selector (scan, pick, connect)
- `provision` — idempotent installer: avahi/mDNS, swap, Tailscale, and tools
- Avahi/mDNS is active from first boot: `homeless.local` on the USB link
- Tailscale for access from anywhere (`sudo tailscale up` once)
- CyberChef, IT-Tools, and Homer served locally after provisioning; browser
  workloads run on the client, not the Zero's CPU
- `jq`, `yq`, and `rclone` for terminal-side data and cloud-storage work

## Hardware notes (Zero W)

- Use the micro-USB port **closest to the mini-HDMI** (the data/OTG port).
  The port labeled `PWR IN` is power-only.
- The cable must be a *data* cable, not charge-only.
- Power: the Pi runs off the single cable. If your phone drains or the Pi
  brown-outs, feed the `PWR IN` port from a charger as well.

## Flash an SD card

On a Linux host with the SD card inserted (this wipes the card):

```sh
sudo ./flash.sh /dev/mmcblk0            # adjust device; prompts for username
# Or for unattended use:
sudo ./flash.sh /dev/mmcblk0 --user <username>
```

The script downloads (cached in `.cache/`) and checksum-verifies the official
image and ARMv6-compatible `dnsmasq` packages, writes the image, applies
everything in `overlay/`, injects the selected user's GitHub keys, and prints
the generated password **once**.

On the live Pi, USB DHCP and SSH are ready in about 37 seconds; WiFi,
Tailscale, and browser tools continue starting in the background. Then:

```sh
ssh <username>@10.55.0.1        # from the cabled computer
ssh <username>@homeless.local   # mDNS, if both sides support it
```

## Access paths

| Path | Address | Use |
|---|---|---|
| USB gadget | `10.55.0.1` | Always available after boot; no uplink required |
| Local WiFi | `homeless.local` or the current DHCP address | Same LAN as the Pi |
| Tailscale | `tailscale ip -4` on the Pi | Remote access from the tailnet |

The WiFi address is DHCP-managed. On the Pi, print all active addresses with:

```sh
hostname -I
```

## Daily use

| Command | Purpose |
|---|---|
| `wifi` | scan/select/join a WiFi network (offers `provision` after success) |
| `provision` | install Tailscale & extras (idempotent; `-f` to redo) |
| `sudo tailscale up` | join your tailnet; then `ssh <username>@homeless` from anywhere |
| `webtools-update` | re-download pinned CyberChef, IT-Tools, and Homer static releases |

## Browser tools

Run `provision` once while the Pi has WiFi. It installs static releases and
starts nginx for CyberChef plus two small Python file servers:

| Tool | USB URL | WiFi/Tailscale URL | Purpose |
|---|---|---|---|
| Homer | `http://10.55.0.1` | `http://<pi-address>` | Static replacement for Homepage |
| CyberChef | `http://10.55.0.1:8080` | `http://<pi-address>:8080` | GCHQ data-transform toolkit, served gzip-compressed by nginx |
| IT-Tools | `http://10.55.0.1:8082` | `http://<pi-address>:8082` | Developer, IP, encoding, and network utilities |

The services also listen on WiFi and Tailscale interfaces. Homer always has
local (`homeless.local`) tool cards; rerun `webtools-update` after
`tailscale up` to add cards for the current tailnet IP. The download hashes are
pinned in `webtools-update`.

CyberChef is served by nginx so the release's precompressed browser assets are
used. Homer and IT-Tools are static sites served by small Python HTTP services.

## Using it with an iPhone

1. Cable: iPhone sees Settings → **Ethernet**; Termius → host `10.55.0.1`,
   user chosen during flashing. Works with zero other connectivity.
2. Internet stays on the iPhone: the cable link deliberately advertises
   **no** default route and **no** DNS (`etc/dnsmasq.d/usb0.conf` sends
   zero-length router/DNS options), so iOS keeps using WiFi/cellular and
   only traffic to `10.55.0.x` goes down the cable. Re-adding
   `option:router,10.55.0.1` / `option:dns-server,...` would capture the
   phone's whole connection again — don't.
3. Uplink for the Pi itself: enable Personal Hotspot on the iPhone, run
   `wifi` on the Pi and join it. iOS does not share its internet *down*
   the cable to a USB gadget — the Pi's uplink is always WiFi (or
   Bluetooth PAN, unsupported here).
4. Away from WiFi but cabled? `sudo tailscale up` beforehand means you
   can still reach the Pi through the tailnet whenever either side has
   any internet.

## Why not Ubuntu / opencode?

- **Ubuntu** has no ARMv6 build; the Zero W's CPU predates even armv7.
  Raspberry Pi OS Lite is the maintained Debian-based option for this board.
- **opencode** ships only linux-x64/linux-arm64 binaries; ARMv6 cannot execute
  them. To run opencode on-device, move to an ARMv8 board (Pi Zero 2 W or
  newer) — these scripts are written to be reusable there.

## Repo layout

```
flash.sh                  build a card end-to-end (run with sudo)
LICENSE                   MIT license
overlay/boot/             boot-partition additions (ssh marker)
overlay/rootfs/           files copied into the root filesystem
  kernel g_ether module                         USB NIC bring-up
  usr/local/bin/wifi | provision                on-device tools
  etc/dnsmasq.d/usb0.conf                       DHCP/DNS for the cable link
  etc/NetworkManager/system-connections/usb0.nmconnection
.cache/                   downloaded images (gitignored)
```

## Troubleshooting

| Symptom | Fix |
|---|---|
| No new Ethernet adapter on the host | use a normal data cable (not an OTG adapter), HDMI-side port, or check `lsmod \| grep g_ether` |
| Host gets no IP | `systemctl status dnsmasq` on the Pi (serial console or known-good boot) |
| Windows shows no adapter | try another USB port/cable and confirm `g_ether` is loaded on the Pi |
| `wifi` shows nothing | check `rfkill list`, `nmcli radio` |
| First boot seems stuck | Trixie expands the rootfs on first boot; give it ~2 min |
| iPhone loses internet while cabled | Confirm `dnsmasq` is active; USB DHCP deliberately advertises no router or DNS |
| Pi is memory-constrained | zram plus a 512 MB swapfile absorb package-install and service spikes; swap is a safety net, not normal working memory |

## HDMI diagnostics

For a live, terminal-native view from a USB HDMI capture device, install
`ffmpeg`, copy the helper to the Pi, then open a plain Ghostty SSH tab (not a
Herdr pane):

```sh
scp scripts/stream-hdmi-1fps.sh <username>@<host>:~
ssh -t <username>@<host> 'sudo apt-get install -y ffmpeg && ~/stream-hdmi-1fps.sh'
```

It captures `/dev/video0` at its required 30 FPS, renders one PNG per second
through Ghostty's Kitty graphics protocol, and exits with `Ctrl-C`.

## License

This project is licensed under the [MIT License](LICENSE).

## References

- Ben Hardill / SchwarzTech: iPad + Pi Zero gadget recipes
- TalalMash gist: ECM+RNDIS composite compatible with iOS 13+
- raspberrypi/rpi-usb-gadget docs (Trixie gadget mode background)
