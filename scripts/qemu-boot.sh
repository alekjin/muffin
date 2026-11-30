#!/bin/sh
# Boot a raw disk image as a USB stick in QEMU (x86_64) and save screenshots.
# Usage: scripts/qemu-boot.sh <disk.img> <uefi|bios> <out-prefix> <seconds>...
#   e.g. scripts/qemu-boot.sh usb.img uefi /tmp/shot 20 120   -> /tmp/shot-20.png, /tmp/shot-120.png
set -e
img="$1"; fw="$2"; out="$3"; shift 3
share=$(brew --prefix qemu)/share/qemu
sock=$(mktemp -u /tmp/muffin-qmon.XXXXXX)
fwargs=""
[ "$fw" = "uefi" ] && fwargs="-drive if=pflash,format=raw,readonly=on,file=$share/edk2-x86_64-code.fd"
# -cpu max: Windows 11 24H2+ needs x86-64-v2 (SSE4.2/POPCNT). snapshot=on: never write the image.
qemu-system-x86_64 -cpu max -m 4096 -smp 2 $fwargs \
  -drive if=none,id=usb,format=raw,snapshot=on,file="$img" \
  -device qemu-xhci -device usb-storage,drive=usb,bootindex=0 \
  -display none -monitor unix:"$sock",server,nowait &
pid=$!
elapsed=0
for t in "$@"; do
  sleep $((t - elapsed)); elapsed=$t
  printf 'screendump %s-%s.ppm\n' "$out" "$t" | nc -U "$sock" >/dev/null || true
  sleep 1
  sips -s format png "$out-$t.ppm" --out "$out-$t.png" >/dev/null && rm -f "$out-$t.ppm"
  echo "$out-$t.png"
done
printf 'quit\n' | nc -U "$sock" >/dev/null || true
wait $pid 2>/dev/null || true
rm -f "$sock"
