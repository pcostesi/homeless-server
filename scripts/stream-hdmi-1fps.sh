#!/usr/bin/env bash
# Stream a V4L2 capture device as 1 FPS PNG frames using Kitty graphics.
# Run directly in Ghostty over SSH, not through Herdr:
#   ssh -t "$USER@home-server.local" /path/to/stream-hdmi-1fps.sh
set -euo pipefail

DEVICE=${1:-/dev/video0}
FRAME_DIR=$(mktemp -d "${TMPDIR:-/tmp}/homeless-hdmi.XXXXXX")
IMAGE_ID=9001
FFMPEG_PID=""

cleanup() {
    if [ -n "$FFMPEG_PID" ]; then
        kill "$FFMPEG_PID" 2>/dev/null || true
        wait "$FFMPEG_PID" 2>/dev/null || true
    fi
    printf $'\033_Ga=d,d=I,i=%s,q=2\033\\' "$IMAGE_ID"
    printf '\033[?25h\033[?1049l'
    rm -rf "$FRAME_DIR"
}
trap cleanup EXIT INT TERM

show_frame() {
    local encoded chunk more first

    encoded=$(base64 -w0 "$1")
    first=1
    # a=T places at the cursor. Reset it so successive frames never drift.
    printf '\033[H'
    printf $'\033_Ga=d,d=I,i=%s,q=2\033\\' "$IMAGE_ID"
    while [ -n "$encoded" ]; do
        chunk=${encoded:0:4096}
        encoded=${encoded:4096}
        if [ -n "$encoded" ]; then more=1; else more=0; fi
        if [ "$first" -eq 1 ]; then
            printf $'\033_Ga=T,f=100,i=%s,c=90,r=32,q=2,m=%s;%s\033\\' \
                "$IMAGE_ID" "$more" "$chunk"
            first=0
        else
            printf $'\033_Gm=%s;%s\033\\' "$more" "$chunk"
        fi
    done
}

# Keep the viewer separate from the shell's normal scrollback.
printf '\033[?1049h\033[?25l\033[2J\033[H'

# The MacroSilicon capture device accepts 30 FPS input; the filter emits one
# completed PNG per second for the terminal renderer.
ffmpeg -hide_banner -loglevel error \
    -f v4l2 -video_size 1280x720 -framerate 30 -i "$DEVICE" \
    -vf fps=1 "$FRAME_DIR/frame-%06d.png" &
FFMPEG_PID=$!

frame=1
while kill -0 "$FFMPEG_PID" 2>/dev/null; do
    path=$(printf '%s/frame-%06d.png' "$FRAME_DIR" "$frame")
    if [ -s "$path" ]; then
        show_frame "$path"
        frame=$((frame + 1))
    else
        sleep 0.1
    fi
done

wait "$FFMPEG_PID"
